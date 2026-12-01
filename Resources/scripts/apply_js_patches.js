#!/usr/bin/env node
'use strict';

/**
 * Pure deterministic JS module patcher for Antigravity 2.x app.asar.
 * Reads a directory of extracted target JS files, patches them cleanly in place,
 * and outputs JSON summary of patched relative paths.
 */

const fs = require('fs');
const path = require('path');

const SCRIPT_DIR = __dirname;
const SIG_START = '/* __ANTIGRAVITY_ZH_CN_V2_START__ */';
const SIG_END = '/* __ANTIGRAVITY_ZH_CN_V2_END__ */';

const mainPatches = require(path.join(SCRIPT_DIR, 'main_patches_zh_cn.js'));

function buildPreloadPayload() {
  const dictPath = path.join(SCRIPT_DIR, 'super_dict_zh_cn.json');
  const runtimePath = path.join(SCRIPT_DIR, 'preload_runtime_zh_cn.js');
  const dict = JSON.parse(fs.readFileSync(dictPath, 'utf8'));
  const runtimeTemplate = fs.readFileSync(runtimePath, 'utf8');
  const dictJson = JSON.stringify(dict);
  return runtimeTemplate
    .replace('__USE_TW_PLACEHOLDER__', 'false')
    .replace('DICT_PLACEHOLDER', () => dictJson);
}

function getAllTargetPaths() {
  const set = new Set([
    'dist/preload.js',
    'dist/utils.js',
    'dist/menu.js',
    'dist/tray.js',
    'dist/loadingOverlay.js',
    'dist/updater.js',
    ...(mainPatches.MAIN_PROCESS_PATCH_TARGETS || []),
  ]);
  return Array.from(set);
}

function main() {
  const cmd = process.argv[2];
  if (cmd === '--list-targets') {
    process.stdout.write(JSON.stringify(getAllTargetPaths()));
    return;
  }

  const workDir = process.argv[3];
  if (cmd !== '--patch-dir' || !workDir) {
    console.error('Usage: apply_js_patches.js --list-targets | --patch-dir <dir>');
    process.exit(1);
  }

  const preloadPayload = buildPreloadPayload();
  const targets = getAllTargetPaths();
  const modified = [];

  // Suppress noisy console.log from helper module during JSON output
  const origLog = console.log;
  const logs = [];
  console.log = (...a) => logs.push(a.join(' '));

  try {
    for (const rel of targets) {
      const full = path.join(workDir, rel);
      if (!fs.existsSync(full)) continue;
      const orig = fs.readFileSync(full, 'utf8');
      let next = orig;

      if (rel === 'dist/preload.js') {
        next = mainPatches.patchPreloadJs(next, preloadPayload, SIG_START, SIG_END);
      } else if (rel === 'dist/utils.js') {
        next = mainPatches.patchUtilsJs(next, SIG_START, SIG_END);
      } else if (rel === 'dist/menu.js') {
        next = mainPatches.patchMenuJs(next, false);
      } else if (rel === 'dist/tray.js') {
        next = mainPatches.patchTrayJs(next, false);
      } else if (rel === 'dist/loadingOverlay.js') {
        next = mainPatches.patchLoadingOverlayJs(next, false);
        next = next
          .replace("minimize: 'Minimize',", "minimize: '最小化',")
          .replace("maximize: 'Maximize',", "maximize: '最大化',")
          .replace("close: 'Close',", "close: '关闭',");
      } else if (rel === 'dist/updater.js') {
        // hookOptions = null -> strictly UI localization only, zero spawn/auto-heal hooks
        next = mainPatches.patchUpdaterJs(next, false, null);
      } else {
        const res = mainPatches.patchMainProcessModule(rel, next, false);
        if (typeof res === 'string') {
          next = res;
        } else if (res && typeof res.content === 'string') {
          next = res.content;
        }
      }

      if (next !== orig) {
        fs.writeFileSync(full, next, 'utf8');
        modified.push(rel);
      }
    }
  } finally {
    console.log = origLog;
  }

  process.stdout.write(JSON.stringify({ modified, logCount: logs.length }));
}

main();
