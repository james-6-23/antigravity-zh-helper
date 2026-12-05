// Zed 简体中文界面注入库 (libzedzh.dylib)
//
// Zed 是 Rust + GPUI 原生应用，没有 asar / DOM。GPUI 在 macOS 上排版每一行界面文字时都会调用
// CoreText 的 CTLineCreateWithAttributedString（见 zed/crates/gpui_apple/src/text_system.rs
// 的 layout_line）。本库通过 dyld interpose 拦截该函数：
//   * 仅处理来自 Zed 主程序的调用；
//   * 跳过等宽字体（编辑器正文、终端、代码块均使用等宽 buffer 字体）；
//   * 仅对「整行精确命中词典」或「命中 {} 占位句式」的文本替换为中文；
//   * 译文 UTF-16 长度不得超过原文：GPUI 会把字形索引映射回原文字节偏移，
//     保持译文不长于原文可确保所有字形都落在原文范围内，不会被截断。
// 原生菜单栏、NSAlert 弹窗、打开面板按钮通过 ObjC swizzle 翻译。
//
// 词典：Zed.app/Contents/Resources/zed_zh_cn.json（{"English": "中文"}，键中可含 {} / {name} 占位符）
// 临时关闭：defaults write dev.zed.Zed ZedZhDisabled -bool YES   （或环境变量 ZED_ZH_DISABLE=1）
// 收集未翻译文本：ZED_ZH_LOG=/tmp/zed-zh-miss.txt

#import <AppKit/AppKit.h>
#import <CoreText/CoreText.h>
#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <objc/runtime.h>

#define ZEDZH_MAX_LEN 400

@interface ZedZhPattern : NSObject
@property(nonatomic, strong) NSRegularExpression *regex;
@property(nonatomic, copy) NSString *anchor;          // 最长的字面片段，用于快速预筛
@property(nonatomic, copy) NSArray<NSString *> *parts; // 译文字面片段（count = slots.count + 1）
@property(nonatomic, copy) NSArray<NSNumber *> *slots; // 每个译文占位符对应的捕获组序号（1 起）
@property(nonatomic) NSUInteger literalLength;
@end
@implementation ZedZhPattern
@end

static BOOL gEnabled = NO;
static NSDictionary<NSString *, NSString *> *gExact;
static NSArray<ZedZhPattern *> *gPatterns;
static NSCache<NSString *, NSString *> *gCache; // 原文 -> 译文（未命中存 @""）
static const struct mach_header *gMainHeader;
static NSString *gLogPath;
static NSMutableSet<NSString *> *gLogged;
static NSCharacterSet *gCJK;

#pragma mark - 词典加载

static NSString *dictPath(void) {
    NSString *env = NSProcessInfo.processInfo.environment[@"ZED_ZH_DICT"];
    if (env.length) return env;
    return [NSBundle.mainBundle pathForResource:@"zed_zh_cn" ofType:@"json"];
}

// 解析 "{}"、"{name}"、"{0}"、"{:?}" 等 Rust 格式占位符；返回 (字面片段数组, 占位符名数组)
static void splitPlaceholders(NSString *s, NSMutableArray<NSString *> *parts, NSMutableArray<NSString *> *names) {
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"\\{([A-Za-z0-9_]*)(?::[^{}]*)?\\}" options:0 error:nil];
    __block NSUInteger cursor = 0;
    [re enumerateMatchesInString:s options:0 range:NSMakeRange(0, s.length) usingBlock:^(NSTextCheckingResult *m, NSMatchingFlags f, BOOL *stop) {
        [parts addObject:[s substringWithRange:NSMakeRange(cursor, m.range.location - cursor)]];
        NSRange nr = [m rangeAtIndex:1];
        [names addObject:nr.location == NSNotFound ? @"" : [s substringWithRange:nr]];
        cursor = NSMaxRange(m.range);
    }];
    [parts addObject:[s substringFromIndex:cursor]];
}

static NSUInteger letterCount(NSString *s) {
    NSUInteger n = 0;
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')) n++;
    }
    return n;
}

static ZedZhPattern *buildPattern(NSString *key, NSString *value) {
    NSMutableArray *kParts = [NSMutableArray array], *kNames = [NSMutableArray array];
    splitPlaceholders(key, kParts, kNames);
    if (kNames.count == 0 || kNames.count > 4) return nil;
    NSString *literal = [kParts componentsJoinedByString:@""];
    if (letterCount(literal) < 4) return nil; // 过于宽泛的句式（如 "{} {}"）直接丢弃

    NSMutableString *rx = [NSMutableString stringWithString:@"^"];
    NSString *anchor = @"";
    for (NSUInteger i = 0; i < kParts.count; i++) {
        NSString *p = kParts[i];
        [rx appendString:[NSRegularExpression escapedPatternForString:p]];
        if (p.length > anchor.length) anchor = p;
        if (i < kNames.count) [rx appendString:@"(.+?)"];
    }
    [rx appendString:@"$"];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:rx options:0 error:nil];
    if (!re) return nil;

    NSMutableArray *vParts = [NSMutableArray array], *vNames = [NSMutableArray array];
    splitPlaceholders(value, vParts, vNames);
    NSMutableArray<NSNumber *> *slots = [NSMutableArray array];
    NSUInteger positional = 0;
    for (NSString *name in vNames) {
        NSUInteger idx = NSNotFound;
        if (name.length && ![name rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].length) {
            idx = (NSUInteger)name.integerValue;             // {0}
        } else if (name.length) {
            idx = [kNames indexOfObject:name];               // {name}
        } else {
            // {}：按顺序取原文中的下一个匿名占位符
            NSUInteger seen = 0;
            for (NSUInteger k = 0; k < kNames.count; k++) {
                if ([kNames[k] length] == 0) {
                    if (seen == positional) { idx = k; break; }
                    seen++;
                }
            }
            positional++;
        }
        if (idx == NSNotFound || idx >= kNames.count) return nil;
        [slots addObject:@(idx + 1)];
    }

    ZedZhPattern *p = [ZedZhPattern new];
    p.regex = re;
    p.anchor = anchor;
    p.parts = vParts;
    p.slots = slots;
    p.literalLength = literal.length;
    return p;
}

static void loadDictionary(void) {
    NSString *path = dictPath();
    NSData *data = path ? [NSData dataWithContentsOfFile:path] : nil;
    id obj = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    NSMutableDictionary *exact = [NSMutableDictionary dictionary];
    NSMutableArray *patterns = [NSMutableArray array];
    if ([obj isKindOfClass:NSDictionary.class]) {
        [(NSDictionary *)obj enumerateKeysAndObjectsUsingBlock:^(id k, id v, BOOL *stop) {
            if (![k isKindOfClass:NSString.class] || ![v isKindOfClass:NSString.class]) return;
            NSString *key = k, *val = v;
            if (!key.length || !val.length || [key isEqualToString:val]) return;
            if ([key rangeOfString:@"{"].location != NSNotFound && [key rangeOfString:@"}"].location != NSNotFound) {
                ZedZhPattern *p = buildPattern(key, val);
                if (p) [patterns addObject:p];
            } else {
                exact[key] = val;
            }
        }];
    }
    [patterns sortUsingComparator:^NSComparisonResult(ZedZhPattern *a, ZedZhPattern *b) {
        if (a.literalLength == b.literalLength) return NSOrderedSame;
        return a.literalLength > b.literalLength ? NSOrderedAscending : NSOrderedDescending;
    }];
    gExact = exact;
    gPatterns = patterns;
}

#pragma mark - 翻译

static void logMiss(NSString *s) {
    if (!gLogPath || s.length < 2 || s.length > 160 || letterCount(s) < 2) return;
    @synchronized(gLogged) {
        if ([gLogged containsObject:s]) return;
        [gLogged addObject:s];
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:gLogPath];
        if (!fh) {
            [NSFileManager.defaultManager createFileAtPath:gLogPath contents:nil attributes:nil];
            fh = [NSFileHandle fileHandleForWritingAtPath:gLogPath];
        }
        [fh seekToEndOfFile];
        NSString *line = [[s stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"] stringByAppendingString:@"\n"];
        [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        [fh closeFile];
    }
}

static NSString *lookupCore(NSString *s) {
    NSString *hit = gExact[s];
    if (hit) return hit;
    for (ZedZhPattern *p in gPatterns) {
        if (p.anchor.length && [s rangeOfString:p.anchor].location == NSNotFound) continue;
        NSTextCheckingResult *m = [p.regex firstMatchInString:s options:0 range:NSMakeRange(0, s.length)];
        if (!m) continue;
        NSMutableString *out = [NSMutableString stringWithString:p.parts[0]];
        for (NSUInteger i = 0; i < p.slots.count; i++) {
            NSRange r = [m rangeAtIndex:p.slots[i].unsignedIntegerValue];
            if (r.location != NSNotFound) [out appendString:[s substringWithRange:r]];
            [out appendString:p.parts[i + 1]];
        }
        return out;
    }
    return nil;
}

// 精确匹配 → 去除首尾空白 → 去除末尾 "…" / "..." / ":" 后再匹配
static NSString *translateUncached(NSString *s) {
    NSString *hit = lookupCore(s);
    if (hit) return hit;
    NSString *trimmed = [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!trimmed.length) return nil;
    if (trimmed.length != s.length) {
        hit = lookupCore(trimmed);
    }
    NSString *suffix = @"";
    if (!hit) {
        for (NSString *suf in @[ @"…", @"...", @":", @"：" ]) {
            if (trimmed.length > suf.length && [trimmed hasSuffix:suf]) {
                NSString *h = lookupCore([trimmed substringToIndex:trimmed.length - suf.length]);
                if (h) { hit = h; suffix = suf; }
                break;
            }
        }
    }
    if (!hit) return nil;
    if (suffix.length && ![hit hasSuffix:suffix]) hit = [hit stringByAppendingString:[suffix isEqualToString:@":"] ? @"：" : suffix];
    if (trimmed.length == s.length) return hit;
    NSRange r = [s rangeOfString:trimmed];
    return [NSString stringWithFormat:@"%@%@%@", [s substringToIndex:r.location], hit, [s substringFromIndex:NSMaxRange(r)]];
}

static NSString *translate(NSString *s) {
    if (!gEnabled || s.length == 0 || s.length > ZEDZH_MAX_LEN) return nil;
    NSString *cached = [gCache objectForKey:s];
    if (cached) return cached.length ? cached : nil;
    NSString *t = nil;
    // 已含中文的文本（用户内容或已翻译文本）一律跳过
    if (letterCount(s) > 0 && [s rangeOfCharacterFromSet:gCJK].location == NSNotFound) {
        t = translateUncached(s);
    }
    [gCache setObject:(t ?: @"") forKey:s];
    if (!t) logMiss(s);
    return t;
}

#pragma mark - CoreText 拦截

static CTLineRef zedzh_CTLineCreateWithAttributedString(CFAttributedStringRef attr) {
    if (gEnabled && attr) {
        @autoreleasepool {
            Dl_info info;
            void *caller = __builtin_return_address(0);
            CFIndex len = CFAttributedStringGetLength(attr);
            if (len > 0 && len <= ZEDZH_MAX_LEN && dladdr(caller, &info) && info.dli_fbase == (void *)gMainHeader) {
                CFDictionaryRef attrs = CFAttributedStringGetAttributes(attr, 0, NULL);
                CTFontRef font = attrs ? (CTFontRef)CFDictionaryGetValue(attrs, kCTFontAttributeName) : NULL;
                BOOL mono = font && (CTFontGetSymbolicTraits(font) & kCTFontTraitMonoSpace);
                if (font && !mono) {
                    NSString *s = (__bridge NSString *)CFAttributedStringGetString(attr);
                    NSString *t = translate(s);
                    if (t && t.length <= (NSUInteger)len) {
                        CFMutableAttributedStringRef m = CFAttributedStringCreateMutable(kCFAllocatorDefault, 0);
                        CFAttributedStringReplaceString(m, CFRangeMake(0, 0), (__bridge CFStringRef)t);
                        CFAttributedStringSetAttributes(m, CFRangeMake(0, (CFIndex)t.length), attrs, true);
                        CTLineRef line = CTLineCreateWithAttributedString(m);
                        CFRelease(m);
                        return line;
                    }
                }
            }
        }
    }
    return CTLineCreateWithAttributedString(attr);
}

__attribute__((used)) static const struct {
    const void *replacement;
    const void *original;
} zedzh_interposers[] __attribute__((section("__DATA,__interpose"))) = {
    {(const void *)zedzh_CTLineCreateWithAttributedString, (const void *)CTLineCreateWithAttributedString},
};

#pragma mark - AppKit（菜单栏 / 弹窗 / 打开面板）

static NSString *tr(NSString *s) {
    if (![s isKindOfClass:NSString.class]) return s;
    return translate(s) ?: s;
}

static IMP o_itemInit, o_itemSetTitle, o_menuInit, o_menuSetTitle;
static IMP o_alertMsg, o_alertInfo, o_alertBtn, o_panelPrompt, o_panelMessage;

static id h_itemInit(id self, SEL _cmd, NSString *t, SEL a, NSString *k) {
    return ((id (*)(id, SEL, NSString *, SEL, NSString *))o_itemInit)(self, _cmd, tr(t), a, k);
}
static void h_itemSetTitle(id self, SEL _cmd, NSString *t) { ((void (*)(id, SEL, NSString *))o_itemSetTitle)(self, _cmd, tr(t)); }
static id h_menuInit(id self, SEL _cmd, NSString *t) { return ((id (*)(id, SEL, NSString *))o_menuInit)(self, _cmd, tr(t)); }
static void h_menuSetTitle(id self, SEL _cmd, NSString *t) { ((void (*)(id, SEL, NSString *))o_menuSetTitle)(self, _cmd, tr(t)); }
static void h_alertMsg(id self, SEL _cmd, NSString *t) { ((void (*)(id, SEL, NSString *))o_alertMsg)(self, _cmd, tr(t)); }
static void h_alertInfo(id self, SEL _cmd, NSString *t) { ((void (*)(id, SEL, NSString *))o_alertInfo)(self, _cmd, tr(t)); }
static id h_alertBtn(id self, SEL _cmd, NSString *t) { return ((id (*)(id, SEL, NSString *))o_alertBtn)(self, _cmd, tr(t)); }
static void h_panelPrompt(id self, SEL _cmd, NSString *t) { ((void (*)(id, SEL, NSString *))o_panelPrompt)(self, _cmd, tr(t)); }
static void h_panelMessage(id self, SEL _cmd, NSString *t) { ((void (*)(id, SEL, NSString *))o_panelMessage)(self, _cmd, tr(t)); }

static void swizzle(Class c, SEL sel, IMP imp, IMP *orig) {
    Method m = class_getInstanceMethod(c, sel);
    if (!m) return;
    // 确保替换的是本类自己的实现，而不是父类方法
    class_addMethod(c, sel, method_getImplementation(m), method_getTypeEncoding(m));
    m = class_getInstanceMethod(c, sel);
    *orig = method_setImplementation(m, imp);
}

#pragma mark - 初始化

__attribute__((constructor)) static void zedzh_init(void) {
    @autoreleasepool {
        for (uint32_t i = 0; i < _dyld_image_count(); i++) {
            const struct mach_header *h = _dyld_get_image_header(i);
            if (h && h->filetype == MH_EXECUTE) { gMainHeader = h; break; }
        }
        // 只在 Zed 主程序中生效（防止被子进程意外继承）
        NSString *bundleId = NSBundle.mainBundle.bundleIdentifier ?: @"";
        if (![bundleId hasPrefix:@"dev.zed.Zed"]) return;
        if (getenv("ZED_ZH_DISABLE") || [NSUserDefaults.standardUserDefaults boolForKey:@"ZedZhDisabled"]) return;

        gCJK = [NSCharacterSet characterSetWithRange:NSMakeRange(0x4E00, 0x9FFF - 0x4E00 + 1)];
        gCache = [NSCache new];
        gCache.countLimit = 20000;
        const char *logPath = getenv("ZED_ZH_LOG");
        if (logPath && *logPath) {
            gLogPath = [NSString stringWithUTF8String:logPath];
            gLogged = [NSMutableSet set];
        }
        loadDictionary();
        if (gExact.count == 0 && gPatterns.count == 0) return;
        gEnabled = YES;

        swizzle(NSMenuItem.class, @selector(initWithTitle:action:keyEquivalent:), (IMP)h_itemInit, &o_itemInit);
        swizzle(NSMenuItem.class, @selector(setTitle:), (IMP)h_itemSetTitle, &o_itemSetTitle);
        swizzle(NSMenu.class, @selector(initWithTitle:), (IMP)h_menuInit, &o_menuInit);
        swizzle(NSMenu.class, @selector(setTitle:), (IMP)h_menuSetTitle, &o_menuSetTitle);
        swizzle(NSAlert.class, @selector(setMessageText:), (IMP)h_alertMsg, &o_alertMsg);
        swizzle(NSAlert.class, @selector(setInformativeText:), (IMP)h_alertInfo, &o_alertInfo);
        swizzle(NSAlert.class, @selector(addButtonWithTitle:), (IMP)h_alertBtn, &o_alertBtn);
        swizzle(NSSavePanel.class, @selector(setPrompt:), (IMP)h_panelPrompt, &o_panelPrompt);
        swizzle(NSSavePanel.class, @selector(setMessage:), (IMP)h_panelMessage, &o_panelMessage);
        NSLog(@"[zed-zh] 简体中文注入已启用：%lu 条词条，%lu 条句式", (unsigned long)gExact.count, (unsigned long)gPatterns.count);
    }
}
