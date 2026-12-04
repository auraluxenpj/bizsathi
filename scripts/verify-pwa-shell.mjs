import { existsSync, readFileSync, readdirSync, writeFileSync } from "node:fs";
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
let html = readFileSync(shellPath, "utf8");

if (!html.includes("<html") || !html.includes("</html>")) {
  throw new Error("PWA shell is not a complete HTML document");
}
if (!html.includes("/assets/")) {
  throw new Error("PWA shell does not reference versioned application assets");
}
if (/<form\b/i.test(html) || /<input\b/i.test(html) || /Sign in to continue to your business workspace/i.test(html)) {
  throw new Error("PWA shell contains route-specific sign-in UI instead of the pending shell");
}
for (const marker of ["Your BizSathi Nepal business and authorized branch overview", "Welcome back", "Total sales"]) {
  if (html.includes(marker)) throw new Error(`PWA shell unexpectedly contains route content: ${marker}`);
}
const body = html.match(/<body[^>]*>([\s\S]*?)<\/body>/i)?.[1] ?? "";
const visibleBody = body.replace(/<!--[\s\S]*?-->/g, "").replace(/<script\b[\s\S]*?<\/script>/gi, "").trim();
if (visibleBody) throw new Error("PWA shell body must remain empty until the client router hydrates");
if (/[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}/i.test(html) || /\b[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\b/i.test(html)) {
  throw new Error("PWA shell contains an email address or UUID-like user identifier");
}

const marker = '<meta name="bizsathi-pwa-shell" content="public-static-v1"/>';
if (!html.includes(marker)) {
  if (!html.includes("</head>")) throw new Error("PWA shell has no closing head element for its public marker");
  html = html.replace("</head>", `${marker}</head>`);
  writeFileSync(shellPath, html);
}
if (!html.includes(marker)) throw new Error("PWA shell public marker was not written");
console.log(`Verified public, empty PWA shell: ${shellPath} (${Buffer.byteLength(html)} bytes)`);
