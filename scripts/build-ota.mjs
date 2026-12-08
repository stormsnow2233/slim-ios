import { execFileSync } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const ROOT = process.cwd();
const OUT_DIR = path.join(ROOT, 'dist-ota');
const OUT_RES_DIR = path.join(OUT_DIR, 'resources');
const BUNDLE_OUT = path.join(OUT_DIR, 'main.jsbundle');

const HERMES_MAGIC = Buffer.from([0xc6, 0x1f, 0xbc, 0x03, 0xc1, 0x03, 0x19, 0x1f]);
const RESOURCE_FILES = [
  'builtin_rules.json',
  'ComicPayload.js',
  'fanqie-dc027189e0ba4cd.json',
  'wenku8_index.tsv',
];

function sha256File(filePath) {
  const data = fs.readFileSync(filePath);
  return {
    sha256: crypto.createHash('sha256').update(data).digest('hex'),
    size: data.length,
    head: data.subarray(0, HERMES_MAGIC.length),
  };
}

function findHermesc() {
  const subdir =
    process.platform === 'darwin'
      ? 'osx-bin'
      : process.platform === 'win32'
        ? 'win64-bin'
        : 'linux64-bin';
  const exe = process.platform === 'win32' ? 'hermesc.exe' : 'hermesc';
  const candidates = [
    path.join(ROOT, 'node_modules/react-native/sdks/hermesc', subdir, exe),
    path.join(ROOT, 'node_modules/hermes-compiler/hermesc', subdir, exe),
  ];
  for (const candidate of candidates) {
    if (fs.existsSync(candidate)) {
      if (process.platform !== 'win32') {
        fs.chmodSync(candidate, 0o755);
      }
      return candidate;
    }
  }
  throw new Error(`hermesc not found in:\n${candidates.join('\n')}`);
}

function gitText(args, fallback) {
  try {
    return execFileSync('git', args, { cwd: ROOT, encoding: 'utf8' }).trim() || fallback;
  } catch {
    return fallback;
  }
}

fs.rmSync(OUT_DIR, { recursive: true, force: true });
fs.mkdirSync(OUT_RES_DIR, { recursive: true });

const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'shijuan-ota-'));
const jsBundlePath = path.join(tmpDir, 'main.jsbundle.js');

try {
  const rnCli = path.join(ROOT, 'node_modules/react-native/cli.js');
  console.log('[OTA] Bundling JS via Metro...');
  execFileSync(
    process.execPath,
    [
      rnCli,
      'bundle',
      '--platform',
      'ios',
      '--dev',
      'false',
      '--reset-cache',
      '--entry-file',
      'index.js',
      '--bundle-output',
      jsBundlePath,
    ],
    { cwd: ROOT, stdio: 'inherit' },
  );

  const hermesc = findHermesc();
  console.log(`[OTA] Compiling Hermes bytecode with ${path.relative(ROOT, hermesc)}...`);
  execFileSync(hermesc, ['-w', '-emit-binary', '-O', '-out', BUNDLE_OUT, jsBundlePath], {
    cwd: ROOT,
    stdio: 'inherit',
  });
} finally {
  fs.rmSync(tmpDir, { recursive: true, force: true });
}

const bundleInfo = sha256File(BUNDLE_OUT);
if (!bundleInfo.head.equals(HERMES_MAGIC)) {
  throw new Error(
    `Invalid Hermes magic header in ${BUNDLE_OUT}: ${bundleInfo.head.toString('hex')}`,
  );
}

const resources = {};
for (const fileName of RESOURCE_FILES) {
  const src = path.join(ROOT, 'Shijuan/Resources', fileName);
  if (!fs.existsSync(src)) {
    throw new Error(`Missing resource file: ${src}`);
  }
  const dest = path.join(OUT_RES_DIR, fileName);
  fs.copyFileSync(src, dest);
  const info = sha256File(dest);
  resources[fileName] = {
    path: `resources/${fileName}`,
    sha256: info.sha256,
    size: info.size,
  };
}

const patch = Number(process.env.OTA_PATCH_NUMBER ?? process.env.GITHUB_RUN_NUMBER ?? 1);
const minNativeBuild = Number(process.env.MIN_NATIVE_BUILD ?? 35);
const manifest = {
  bundleVersion: `5.00.${patch}`,
  bundleNumber: 50000 + patch,
  minNativeBuild,
  commit: gitText(['rev-parse', '--short', 'HEAD'], 'local'),
  updatedAt: new Date().toISOString(),
  changelog: gitText(['log', '-1', '--pretty=%s'], 'OTA Bundle Update'),
  bundle: {
    path: 'main.jsbundle',
    sha256: bundleInfo.sha256,
    size: bundleInfo.size,
  },
  resources,
};

fs.writeFileSync(path.join(OUT_DIR, '.nojekyll'), '');
fs.writeFileSync(
  path.join(OUT_DIR, 'ota-manifest.json'),
  `${JSON.stringify(manifest, null, 2)}\n`,
);

console.log(
  `[OTA] Ready: v${manifest.bundleVersion} (#${manifest.bundleNumber}), bundle ${(bundleInfo.size / 1024).toFixed(1)} KB, sha256 ${bundleInfo.sha256.slice(0, 12)}...`,
);
