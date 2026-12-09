#!/usr/bin/env node
//
// ns8-gate.mjs - zero-dependency quality gate for NethServer 8 module repos.
//
// Usage:
//   node scripts/ns8-gate.mjs --root /path/to/ns8-module
//   node scripts/ns8-gate.mjs --root . --strict   # warnings become errors
//
// Modeled on prd-builder/scripts/gate.mjs: every check records an error or a
// warning, --strict promotes warnings, and the exit code is the verdict.
//
import fs from "node:fs";
import path from "node:path";

const args = process.argv.slice(2);
const rootIdx = args.indexOf("--root");
const rootDir =
  rootIdx !== -1 && args[rootIdx + 1] ? path.resolve(args[rootIdx + 1]) : process.cwd();
const strictMode = args.includes("--strict");

const errors = [];
const warnings = [];

function record(severity, msg) {
  if (severity === "error" || (strictMode && severity === "warning")) {
    errors.push(msg);
  } else {
    warnings.push(msg);
  }
}

function checkExists(relPath, severity = "error", hint = "") {
  const full = path.join(rootDir, relPath);
  if (!fs.existsSync(full)) {
    record(severity, `Missing ${relPath}${hint ? ` (${hint})` : ""}`);
    return false;
  }
  return true;
}

function walkFiles(dir, fileList = []) {
  if (!fs.existsSync(dir)) return fileList;
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    if (entry.name === ".git" || entry.name === "node_modules") continue;
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) walkFiles(full, fileList);
    else fileList.push(full);
  }
  return fileList;
}

// Files we read as text: everything else (images, archives, sqlite) is skipped.
const TEXT_EXTENSIONS = new Set([
  "", ".py", ".sh", ".bash", ".service", ".timer", ".conf", ".json", ".env",
  ".js", ".mjs", ".ts", ".vue", ".yml", ".yaml", ".toml", ".md", ".txt", ".robot",
]);
function isTextFile(file) {
  return TEXT_EXTENSIONS.has(path.extname(file).toLowerCase());
}

// ===========================================================================
// 1. Structure and lifecycle
// ===========================================================================
checkExists("build-images.sh", "error", "Required to build and push NS8 rootless images");
checkExists("imageroot/etc/state-include.conf", "error", "Required for NS8 backup/restore");
checkExists("imageroot/actions/restore-module", "warning", "Verify custom restore hooks if stateful");
checkExists("imageroot/actions/destroy-module", "warning", "Destroy hooks: unlink dependencies, delete routes");
checkExists("docs", "warning", "Add /docs architecture and integration notes for future discovery");
checkExists("README.md", "warning", "Document install, configure, backup and debug commands");

// ===========================================================================
// 2. build-images.sh: pinned images and NS8 labels
// ===========================================================================
const buildScriptPath = path.join(rootDir, "build-images.sh");
if (fs.existsSync(buildScriptPath)) {
  const buildText = fs.readFileSync(buildScriptPath, "utf8");
  if (/:latest\b/.test(buildText)) {
    record("error", "build-images.sh uses ':latest' - pin immutable version tags for NS8 reproducibility.");
  }
  if (!buildText.includes("org.nethserver.images")) {
    record("error", "build-images.sh is missing the 'org.nethserver.images' label.");
  }
  if (!buildText.includes("org.nethserver.authorizations")) {
    record("warning", "build-images.sh is missing the 'org.nethserver.authorizations' label.");
  }
  if (!buildText.includes("org.nethserver.rootfull")) {
    record("warning", "build-images.sh does not declare 'org.nethserver.rootfull=0' (rootless default).");
  }
}

// ===========================================================================
// 3. Software Center metadata (root metadata.json or ui/public/metadata.json)
// ===========================================================================
let metadataFile = path.join(rootDir, "metadata.json");
if (!fs.existsSync(metadataFile)) {
  metadataFile = path.join(rootDir, "ui", "public", "metadata.json");
}
const metadataRel = path.relative(rootDir, metadataFile);
if (!fs.existsSync(metadataFile)) {
  record("error", "Missing metadata.json (root or ui/public/metadata.json): required by the Software Center.");
} else {
  try {
    const meta = JSON.parse(fs.readFileSync(metadataFile, "utf8"));
    const metadataDir = path.dirname(metadataFile);
    const requiredFields = ["name", "description", "categories", "authors", "docs", "source"];
    for (const field of requiredFields) {
      if (meta[field] === undefined || meta[field] === null || meta[field] === "") {
        record("error", `${metadataRel} is missing required field '${field}'.`);
      }
    }
    if (meta.description && typeof meta.description === "object" && !meta.description.en) {
      record("error", `${metadataRel} 'description' object must include an 'en' localization key.`);
    }
    // logo / screenshots are optional in the module repo (the forge carries
    // them): when present, the referenced files must exist.
    const assetExists = (rel) =>
      typeof rel === "string" && (rel.startsWith("http") ||
        fs.existsSync(path.join(metadataDir, rel)) || fs.existsSync(path.join(rootDir, rel)));
    if (typeof meta.logo === "string" && meta.logo.trim() !== "" && !assetExists(meta.logo)) {
      record("error", `${metadataRel} 'logo' points to a missing file: ${meta.logo}`);
    }
    if (Array.isArray(meta.screenshots)) {
      if (meta.screenshots.length === 0) {
        record("warning", `${metadataRel} 'screenshots' is empty - the listing will have no previews.`);
      }
      for (const shot of meta.screenshots) {
        if (!assetExists(shot)) record("error", `${metadataRel} 'screenshots' points to a missing file: ${shot}`);
      }
    } else if (meta.screenshots !== undefined) {
      record("error", `${metadataRel} 'screenshots' must be an array of file paths or URLs.`);
    }
    if (!Array.isArray(meta.authors) || meta.authors.length === 0) {
      record("error", `${metadataRel} 'authors' must be a non-empty array.`);
    }
    if (meta.docs && typeof meta.docs === "object") {
      if (!meta.docs.documentation_url || !meta.docs.code_url) {
        record("warning", `${metadataRel} 'docs' should define both 'documentation_url' and 'code_url'.`);
      }
    } else if (meta.docs !== undefined) {
      record("error", `${metadataRel} 'docs' must be an object with documentation_url and code_url.`);
    }
  } catch (err) {
    record("error", `${metadataRel} contains invalid JSON: ${err.message}`);
  }
}

// ===========================================================================
// 4. QEMU Robot Framework E2E coverage (tests/*.robot)
// ===========================================================================
const testsDir = path.join(rootDir, "tests");
if (checkExists("tests", "error", "Required for CI QEMU Robot Framework verification")) {
  const robotFiles = walkFiles(testsDir).filter((f) => f.endsWith(".robot"));
  if (robotFiles.length === 0) {
    record("error", "No Robot Framework suites (tests/*.robot) found for QEMU CI verification.");
  } else {
    const combinedRobot = robotFiles.map((f) => fs.readFileSync(f, "utf8")).join("\n");
    if (!/add-module/i.test(combinedRobot)) {
      record("error", "tests/*.robot does not test module installation ('add-module').");
    }
    if (!/configure-module/i.test(combinedRobot)) {
      record("warning", "tests/*.robot does not exercise 'configure-module'.");
    }
    if (!/remove-module|destroy-module/i.test(combinedRobot)) {
      record("warning", "tests/*.robot does not verify clean module removal ('remove-module').");
    }
    if (!/backup|restore-module/i.test(combinedRobot)) {
      record("warning", "tests/*.robot does not verify the backup/restore lifecycle.");
    }
  }
}

// ===========================================================================
// 5. Security: rootless Podman, secrets in Redis / argv
// ===========================================================================
const imagerootFiles = walkFiles(path.join(rootDir, "imageroot")).filter(isTextFile);
for (const file of imagerootFiles) {
  const rel = path.relative(rootDir, file);
  const lines = fs.readFileSync(file, "utf8").split("\n");

  if (file.endsWith(".py") || !path.extname(file)) {
    lines.forEach((line, idx) => {
      const at = `${rel}:${idx + 1}`;
      if (/rdb\.set\(.*(password|secret|token|private_key)/i.test(line)) {
        record("error", `${at} - secret stored in plain Redis via rdb.set(): use a 0600 envfile or OpenBao.`);
      }
      if (/agent\.set_env\([^)]*(password|secret|token)/i.test(line)) {
        record("error", `${at} - secret passed to agent.set_env() (Redis): keep it in a 0600 file.`);
      }
      if (/\bsudo\b/.test(line) && !line.trim().startsWith("#")) {
        record("warning", `${at} - 'sudo' detected; NS8 modules run as rootless systemd user agents.`);
      }
    });
  }

  if (file.endsWith(".service")) {
    lines.forEach((line, idx) => {
      if (/^ExecStart=.*--(password|secret|token)=/i.test(line.trim())) {
        record("error", `${rel}:${idx + 1} - secret in an ExecStart flag (visible in /proc): use EnvironmentFile.`);
      }
    });
  }
}

// ===========================================================================
// 6. Verdict
// ===========================================================================
console.log(`\nNS8 Module Quality Gate - ${rootDir}${strictMode ? " [STRICT MODE]" : ""}`);
console.log("=".repeat(68));

if (warnings.length > 0) {
  console.log(`\nWARNINGS (${warnings.length}):`);
  warnings.forEach((w) => console.log(`  ⚠ ${w}`));
}
if (errors.length > 0) {
  console.log(`\nERRORS (${errors.length}):`);
  errors.forEach((e) => console.log(`  ✖ ${e}`));
  console.log("\nGATE FAILED\n");
  process.exit(1);
} else {
  console.log("\nGATE PASSED (0 errors)\n");
  process.exit(0);
}
