import { existsSync, readFileSync, readdirSync, statSync } from "node:fs";
import { join } from "node:path";

const candidateRoots = ["dist", ".cloudflare", ".output", "build"];
const shellCandidates = [];
const htmlFiles = [];
const walk = (directory) => {
  if (!existsSync(directory)) return;
  for (const entry of readdirSync(directory, { withFileTypes: true })) {
    const path = join(directory, entry.name);
    if (entry.isDirectory()) walk(path);
    else if (entry.isFile() && entry.name.endsWith(".html")) {
      htmlFiles.push(path);
      if (entry.name === "_shell.html") shellCandidates.push(path);
    }
  }
};

for (const root of candidateRoots) walk(root);

if (shellCandidates.length !== 1) {
  throw new Error(
    `Expected exactly one generated _shell.html; found ${shellCandidates.length}. HTML files found: ${htmlFiles.join(", ") || "(none)"}`,
  );
}

const shellPath = shellCandidates[0];
const html = readFileSync(shellPath, "utf8");

if (!html.includes("<html") || !html.includes("</html>")) {
  throw new Error("PWA shell is not a complete HTML document");
}
if (!html.includes("/assets/")) {
  throw new Error("PWA shell does not reference versioned application assets");
}
// The root route is the public sign-in screen. A route-neutral shell must not
// embed that page's form or any authenticated workspace content.
if (/<form\b/i.test(html) || /Sign in to continue to your business workspace/i.test(html)) {
  throw new Error("PWA shell contains route-specific sign-in UI instead of the pending shell");
}
for (const marker of ["Your BizSathi Nepal business and authorized branch overview", "Welcome back", "Total sales"]) {
  if (html.includes(marker)) throw new Error(`PWA shell unexpectedly contains route content: ${marker}`);
}
console.log(`Verified route-neutral PWA shell: ${shellPath} (${Buffer.byteLength(html)} bytes)`);
