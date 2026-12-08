import { execFileSync } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import zlib from 'node:zlib';

const ROOT = process.cwd();
const OUT_DIR = path.join(ROOT, 'dist-ota');
const OUT_RES_DIR = path.join(OUT_DIR, 'resources');
const BUNDLE_OUT = path.join(OUT_DIR, 'main.jsbundle');
const ZIP_NAME = 'Shijuan-iOS-OTA.zip';
const ZIP_OUT = path.join(OUT_DIR, ZIP_NAME);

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

function createZipArchive(entries, outPath) {
  const localChunks = [];
  const centralChunks = [];
  let offset = 0;

  for (const entry of entries) {
    const nameBuf = Buffer.from(entry.name, 'utf8');
    const raw = fs.readFileSync(entry.filePath);
    const compressed = zlib.deflateRawSync(raw, { level: 9 });
    const useDeflate = compressed.length < raw.length;
    const payload = useDeflate ? compressed : raw;
    const method = useDeflate ? 8 : 0;
    const crc = zlib.crc32(raw) >>> 0;

    // Local File Header (30 bytes + name)
    const localHeader = Buffer.alloc(30);
    localHeader.writeUInt32LE(0x04034b50, 0);
    localHeader.writeUInt16LE(20, 4); // version needed
    localHeader.writeUInt16LE(0x0800, 6); // UTF-8 filename flag
    localHeader.writeUInt16LE(method, 8);
    localHeader.writeUInt16LE(0, 10);
    localHeader.writeUInt16LE(0, 12);
    localHeader.writeUInt32LE(crc, 14);
    localHeader.writeUInt32LE(payload.length, 18);
    localHeader.writeUInt32LE(raw.length, 22);
    localHeader.writeUInt16LE(nameBuf.length, 26);
    localHeader.writeUInt16LE(0, 28);

    localChunks.push(localHeader, nameBuf, payload);

    // Central Directory Header (46 bytes + name)
    const cdHeader = Buffer.alloc(46);
    cdHeader.writeUInt32LE(0x02014b50, 0);
    cdHeader.writeUInt16LE(20, 4);
    cdHeader.writeUInt16LE(20, 6);
    cdHeader.writeUInt16LE(0x0800, 8);
    cdHeader.writeUInt16LE(method, 10);
    cdHeader.writeUInt16LE(0, 12);
    cdHeader.writeUInt16LE(0, 14);
    cdHeader.writeUInt32LE(crc, 16);
    cdHeader.writeUInt32LE(payload.length, 20);
    cdHeader.writeUInt32LE(raw.length, 24);
    cdHeader.writeUInt16LE(nameBuf.length, 28);
    cdHeader.writeUInt16LE(0, 30);
    cdHeader.writeUInt16LE(0, 32);
    cdHeader.writeUInt16LE(0, 34);
    cdHeader.writeUInt16LE(0, 36);
    cdHeader.writeUInt32LE(0, 38);
    cdHeader.writeUInt32LE(offset, 42);

    centralChunks.push(cdHeader, nameBuf);
    offset += localHeader.length + nameBuf.length + payload.length;
  }

  const centralDirSize = centralChunks.reduce((acc, b) => acc + b.length, 0);
  const eocd = Buffer.alloc(22);
  eocd.writeUInt32LE(0x06054b50, 0);
  eocd.writeUInt16LE(0, 4);
  eocd.writeUInt16LE(0, 6);
  eocd.writeUInt16LE(entries.length, 8);
  eocd.writeUInt16LE(entries.length, 10);
  eocd.writeUInt32LE(centralDirSize, 12);
  eocd.writeUInt32LE(offset, 16);
  eocd.writeUInt16LE(0, 20);

  fs.writeFileSync(outPath, Buffer.concat([...localChunks, ...centralChunks, eocd]));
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
const zipEntries = [{ name: 'main.jsbundle', filePath: BUNDLE_OUT }];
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
  zipEntries.push({ name: `resources/${fileName}`, filePath: dest });
}

createZipArchive(zipEntries, ZIP_OUT);
const zipInfo = sha256File(ZIP_OUT);

const patch = Number(process.env.OTA_PATCH_NUMBER ?? process.env.GITHUB_RUN_NUMBER ?? 1);
const minNativeBuild = Number(process.env.MIN_NATIVE_BUILD ?? 39);
const manifest = {
  bundleVersion: `5.01.${patch}`,
  bundleNumber: 50100 + patch,
  minNativeBuild,
  commit: gitText(['rev-parse', '--short', 'HEAD'], 'local'),
  updatedAt: new Date().toISOString(),
  changelog: gitText(['log', '-1', '--pretty=%s'], 'OTA Bundle Update'),
  archive: {
    path: ZIP_NAME,
    sha256: zipInfo.sha256,
    size: zipInfo.size,
  },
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
  `[OTA] Ready: v${manifest.bundleVersion} (#${manifest.bundleNumber}), zip ${(zipInfo.size / 1024).toFixed(1)} KB, bundle ${(bundleInfo.size / 1024).toFixed(1)} KB`,
);
