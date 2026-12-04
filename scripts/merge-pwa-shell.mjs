import { createHash } from "node:crypto";
import {
  cpSync,
  existsSync,
  lstatSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  readdirSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join, relative, resolve, sep } from "node:path";

const outputRoot = resolve(".cloudflare/output/v1");
const productionSnapshot = process.argv[2] ? resolve(process.argv[2]) : "";
if (!productionSnapshot || !existsSync(join(productionSnapshot, "workers/default/bundle/index.js"))) {
  throw new Error("Pass a saved production Build Output directory containing workers/default/bundle/index.js");
}

const workerRelative = join("workers", "default");
const shellWorkerRoot = join(outputRoot, workerRelative);
const shellAssetsRoot = join(shellWorkerRoot, "assets");
const shellFile = join(shellAssetsRoot, "_shell.html");
const snapshotWorkerRoot = join(productionSnapshot, workerRelative);
const snapshotWorkerEntry = join(snapshotWorkerRoot, "bundle", "index.js");

if (!existsSync(shellFile) || !existsSync(snapshotWorkerEntry)) {
  throw new Error("Missing isolated shell or saved production Worker output");
}

const shellHtml = readFileSync(shellFile, "utf8");
const marker = '<meta name="bizsathi-pwa-shell" content="public-static-v1"/>';
if (!shellHtml.includes(marker)) throw new Error("The generated shell is missing its public marker");

const workerHash = (file) => createHash("sha256").update(readFileSync(file)).digest("hex");
const productionWorkerHash = workerHash(snapshotWorkerEntry);
const tempRoot = mkdtempSync(join(tmpdir(), "bizsathi-pwa-merge-"));
const savedShellAssets = join(tempRoot, "shell-assets");

function mergeDirectory(source, destination) {
  mkdirSync(destination, { recursive: true });
  for (const entry of readdirSync(source, { withFileTypes: true })) {
    const sourcePath = join(source, entry.name);
    const destinationPath = join(destination, entry.name);
    if (entry.isDirectory()) {
      mergeDirectory(sourcePath, destinationPath);
      continue;
    }
    if (!entry.isFile()) continue;
    if (existsSync(destinationPath)) {
      if (!lstatSync(destinationPath).isFile() ||
          !readFileSync(sourcePath).equals(readFileSync(destinationPath))) {
        throw new Error(`Shell asset collides with a different production file: ${relative(destination, destinationPath)}`);
      }
    } else {
      cpSync(sourcePath, destinationPath);
    }
  }
}

try {
  // Preserve the shell build's static files before restoring the production Worker build.
  cpSync(shellAssetsRoot, savedShellAssets, { recursive: true });
  const savedShellHtml = readFileSync(join(savedShellAssets, "_shell.html"), "utf8");

  rmSync(outputRoot, { recursive: true, force: true });
  cpSync(productionSnapshot, outputRoot, { recursive: true });

  // Resolve the restored output, not the saved snapshot. All writes must land in the final Build Output.
  const productionWorkerRoot = join(outputRoot, workerRelative);
  const productionAssetsRoot = join(productionWorkerRoot, "assets");
  const productionWorkerEntry = join(productionWorkerRoot, "bundle", "index.js");

  // Add only public client assets and the verified shell. Keep the production Worker bundle/config untouched.
  mergeDirectory(savedShellAssets, productionAssetsRoot);

  if (workerHash(productionWorkerEntry) !== productionWorkerHash) {
    throw new Error("Production Worker entry changed while merging the PWA shell");
  }

  const localAssetRefs = [...new Set(savedShellHtml.match(/\/assets\/[^"'\s<>)]*/g) || [])];
  if (localAssetRefs.length === 0) throw new Error("The shell does not reference any local application assets");
  for (const assetRef of localAssetRefs) {
    const cleanRef = assetRef.split(/[?#]/, 1)[0];
    const target = resolve(productionAssetsRoot, `.${cleanRef}`);
    const relativeTarget = relative(productionAssetsRoot, target);
    if (relativeTarget.startsWith(`..${sep}`) || relativeTarget === ".." || !existsSync(target)) {
      throw new Error(`Shell asset is missing from the restored production output: ${assetRef}`);
    }
  }

  writeFileSync(join(productionAssetsRoot, "_shell.html"), savedShellHtml);
  if (!existsSync(join(productionAssetsRoot, "_shell.html"))) {
    throw new Error("Verified shell is missing from the final production Build Output");
  }
  console.log(
    `Merged verified PWA shell and ${localAssetRefs.length} referenced asset paths into production Build Output; Worker entry SHA-256 unchanged (${productionWorkerHash}).`,
  );
} finally {
  rmSync(tempRoot, { recursive: true, force: true });
}
