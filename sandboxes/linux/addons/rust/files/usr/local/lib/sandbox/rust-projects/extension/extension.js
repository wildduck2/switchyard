/**
 * Keeps rust-analyzer.linkedProjects to the Cargo projects and lone .rs files in the open folders,
 * as they come and go (see projects.js). It writes them into VS Code's machine settings, which are
 * the sandbox's own: sandbox-editor writes them afresh as VS Code starts, where the user settings
 * would stay in the browser across sandboxes
 */
const { execFile } = require("node:child_process")
const fs = require("node:fs")
const path = require("node:path")
const vscode = require("vscode")
const { linkedProjects, settingsWith } = require("./projects")

/** build output, dependencies, and hidden folders such as .git: none holds a project of the learner's */
const SKIP = "{**/target/**,**/node_modules/**,**/.*/**}"
const SKIPPED = /\/(target|node_modules|\.[^/]+)\//

/** the toolchain's sysroot, where rust-analyzer reads the standard library's source, or null without one */
const sysroot = (cwd) => new Promise((resolve) => execFile("rustc", ["--print", "sysroot"], { cwd }, (e, out) => resolve(e ? null : out.trim())))

function activate(context) {
  // VS Code's data folder holds the machine settings beside the extensions' global storage
  const settings = path.resolve(context.globalStorageUri.fsPath, "../../../Machine/settings.json")
  const log = vscode.window.createOutputChannel("Rust projects")
  const sync = async () => {
    const folders = (vscode.workspace.workspaceFolders ?? []).filter((f) => f.uri.scheme === "file")
    const manifests = []
    const sources = []
    for (const f of folders) {
      for (const u of await vscode.workspace.findFiles(new vscode.RelativePattern(f, "**/Cargo.toml"), SKIP, 200)) manifests.push(u.fsPath)
      for (const u of await vscode.workspace.findFiles(new vscode.RelativePattern(f, "**/*.rs"), SKIP, 1000)) sources.push(u.fsPath)
    }
    const linked = linkedProjects(manifests, sources, await sysroot(folders[0]?.uri.fsPath))
    const next = settingsWith(fs.existsSync(settings) ? fs.readFileSync(settings, "utf8") : "", linked)
    if (next === null) return
    fs.writeFileSync(settings, next)
    const what = linked.map((l) => (typeof l === "string" ? l : `${l.crates.length} .rs file(s) outside them`))
    log.appendLine(`rust-analyzer loads ${what.join(", ") || "what it finds on its own"}`)
  }
  let timer
  const later = () => {
    clearTimeout(timer)
    timer = setTimeout(() => sync().catch((e) => log.appendLine(`could not update rust-analyzer's projects: ${e}`)), 500)
  }
  // anything made or deleted outside the skipped folders, since a folder deleted or moved with
  // everything in it reports the folder alone
  const watcher = vscode.workspace.createFileSystemWatcher("**/*", false, true, false)
  const changed = (uri) => {
    if (!SKIPPED.test(`/${vscode.workspace.asRelativePath(uri, false)}`)) later()
  }
  context.subscriptions.push(
    log,
    watcher,
    watcher.onDidCreate(changed),
    watcher.onDidDelete(changed),
    vscode.workspace.onDidChangeWorkspaceFolders(later),
    { dispose: () => clearTimeout(timer) },
  )
  later()
}

module.exports = { activate, deactivate() {} }
