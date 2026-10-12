import { describe, expect, test } from "bun:test"

import { consoleCommands, consoleRuns, parseConsole, runnableCommand } from "../console"

describe("parseConsole", () => {
  test("a prompt line is a command, without its prompt", () => {
    expect(parseConsole("$ docker ps")).toEqual([{ kind: "command", prompt: "$", text: "docker ps" }])
  })

  test("anything else is output", () => {
    expect(parseConsole("CONTAINER ID   IMAGE")).toEqual([{ kind: "output", text: "CONTAINER ID   IMAGE" }])
  })

  test("it keeps the order, so output stays under the command it came from", () => {
    expect(parseConsole("$ echo hi\nhi\n$ echo bye\nbye").map((l) => l.kind)).toEqual(["command", "output", "command", "output"])
  })

  test("a bare prompt is an empty command rather than output", () => {
    expect(parseConsole("$")).toEqual([{ kind: "command", prompt: "$", text: "" }])
  })

  test("output beginning with a dollar sign is not a command", () => {
    // "$HOME is not set" and "$12.00" would otherwise be painted and copied as though typed
    expect(parseConsole("$HOME is not set")).toEqual([{ kind: "output", text: "$HOME is not set" }])
    expect(parseConsole("$12.00")).toEqual([{ kind: "output", text: "$12.00" }])
  })

  test("a blank line is output, so the gaps in a session are kept", () => {
    expect(parseConsole("$ ls\n\nfoo").map((l) => l.kind)).toEqual(["command", "output", "output"])
  })

  test("indented output keeps its indentation", () => {
    expect(parseConsole("  nested")).toEqual([{ kind: "output", text: "  nested" }])
  })
})

describe("a PowerShell prompt", () => {
  test("is a prompt, and is kept as the one it was typed at", () => {
    expect(parseConsole("PS C:\\> docker run -it mcr.microsoft.com/windows/nanoserver cmd")).toEqual([
      { kind: "command", prompt: "PS C:\\>", text: "docker run -it mcr.microsoft.com/windows/nanoserver cmd" },
    ])
  })

  test("copies without the prompt, like any other command", () => {
    expect(consoleCommands("PS C:\\> docker ps\nCONTAINER ID")).toBe("docker ps")
  })

  test("prose about PowerShell is not a prompt", () => {
    // the regex needs a drive and a closing angle bracket, so a sentence cannot open a command
    expect(parseConsole("PS is the PowerShell prompt")[0].kind).toBe("output")
  })
})

describe("consoleCommands", () => {
  test("it hands over the commands alone, ready to paste", () => {
    expect(consoleCommands("$ docker ps\nCONTAINER ID\n$ docker images\nREPOSITORY")).toBe("docker ps\ndocker images")
  })

  test("output only gives nothing to copy", () => {
    expect(consoleCommands("just output\nmore output")).toBe("")
  })

  test("a bare prompt contributes no empty line", () => {
    // an empty line in the clipboard would run as a blank command when pasted
    expect(consoleCommands("$ ls\n$\n$ pwd")).toBe("ls\npwd")
  })

  test("a command holding a quoted format string survives whole", () => {
    const cmd = "docker version --format 'client {{.Client.Version}}, server {{.Server.Version}}'"
    expect(consoleCommands(`$ ${cmd}\nclient 29.8.1, server 29.8.1`)).toBe(cmd)
  })
})

describe("a command continued over several lines", () => {
  test("the continuation is part of the command, not output", () => {
    const r = parseConsole("$ docker run \\\n    --rm alpine")
    expect(r).toHaveLength(1)
    expect(r[0]).toEqual({ kind: "command", prompt: "$", text: "docker run \\\n    --rm alpine" })
  })

  test("the copied text keeps the backslash and the newline, so a shell accepts it", () => {
    expect(consoleCommands("$ docker run \\\n    --rm alpine")).toBe("docker run \\\n    --rm alpine")
  })

  test("it absorbs as many lines as keep ending in a backslash", () => {
    expect(parseConsole("$ a \\\n  b \\\n  c\nout")).toEqual([
      { kind: "command", prompt: "$", text: "a \\\n  b \\\n  c" },
      { kind: "output", text: "out" },
    ])
  })

  test("a trailing backslash on the last line of a block does not hang", () => {
    expect(parseConsole("$ docker run \\")).toEqual([{ kind: "command", prompt: "$", text: "docker run \\" }])
  })

  test("it does not swallow the next command, however the capture was written", () => {
    // a transcript where a continued line is followed by a prompt is malformed, and eating the
    // prompt would merge two commands into one piece of clipboard
    expect(parseConsole("$ a \\\n$ b")).toEqual([
      { kind: "command", prompt: "$", text: "a \\" },
      { kind: "command", prompt: "$", text: "b" },
    ])
  })

  test("output ending in a backslash is left alone", () => {
    expect(parseConsole("C:\\path\\\nnext line")).toEqual([
      { kind: "output", text: "C:\\path\\" },
      { kind: "output", text: "next line" },
    ])
  })
})

describe("consoleRuns", () => {
  test("output under a command is one block", () => {
    expect(consoleRuns("$ ls\nfoo\nbar")).toEqual([
      { kind: "command", prompt: "$", text: "ls" },
      { kind: "output", lines: ["foo", "bar"] },
    ])
  })

  test("a command between two stretches of output splits them", () => {
    expect(consoleRuns("a\n$ ls\nb").map((r) => r.kind)).toEqual(["output", "command", "output"])
  })

  test("consecutive commands stay separate, with no empty block between them", () => {
    expect(consoleRuns("$ ls\n$ pwd")).toEqual([
      { kind: "command", prompt: "$", text: "ls" },
      { kind: "command", prompt: "$", text: "pwd" },
    ])
  })

  test("a session that is all output is one block", () => {
    const r = consoleRuns("a\nb\nc")
    expect(r).toHaveLength(1)
    expect(r[0]).toEqual({ kind: "output", lines: ["a", "b", "c"] })
  })

  test("a continued command stays one block, with its continuation inside it", () => {
    expect(consoleRuns("$ docker run -d \\\n    -e A=1 nginx\nabc123")).toEqual([
      { kind: "command", prompt: "$", text: "docker run -d \\\n    -e A=1 nginx" },
      { kind: "output", lines: ["abc123"] },
    ])
  })

  test("every line survives the grouping", () => {
    const code = "$ docker ps\nCONTAINER\n\nabc123\n$ docker images\nREPOSITORY"
    const lines = consoleRuns(code).flatMap((r) => (r.kind === "command" ? [`${r.prompt} ${r.text}`] : r.lines))
    expect(lines).toEqual(code.split("\n"))
  })
})

describe("runnableCommand", () => {
  test("a command typed on one line runs", () => {
    expect(runnableCommand("docker ps -a")).toBe(true)
    expect(runnableCommand("docker inspect -f '{{.State.Status}}' web")).toBe(true)
  })

  test("a continued command runs, as the shell reads the backslash the way the session shows it", () => {
    expect(runnableCommand("docker run -d \\\n    -e A=1 nginx")).toBe(true)
  })

  test("a heredoc does not, as its body is in the lines after it", () => {
    expect(runnableCommand("cat > run.sh <<'EOF'")).toBe(false)
    expect(runnableCommand('tee f <<"X"')).toBe(false)
    expect(runnableCommand("cat <<-EOF")).toBe(false)
  })

  test("a here-string and a shift are not heredocs", () => {
    expect(runnableCommand("grep a <<< abc")).toBe(true)
    expect(runnableCommand("echo $((1 << 2))")).toBe(true)
  })

  test("a quote left open does not run", () => {
    expect(runnableCommand("docker image inspect -f 'Id={{.Id}}")).toBe(false)
    expect(runnableCommand('echo "one')).toBe(false)
  })

  test("a quote inside the other kind, an escaped quote and a comment leave nothing open", () => {
    expect(runnableCommand(`echo "it's here"`)).toBe(true)
    expect(runnableCommand("echo it\\'s")).toBe(true)
    expect(runnableCommand("ls # what's here")).toBe(true)
  })

  test("a placeholder to fill in does not run, though the same brackets in quotes or a spaced redirect do", () => {
    expect(runnableCommand("sbx exec <SANDBOX> -- which <TOOL>")).toBe(false)
    expect(runnableCommand("export ANTHROPIC_API_KEY=<your_key>")).toBe(false)
    expect(runnableCommand(`echo "<h1>hello</h1>" > index.html`)).toBe(true)
    expect(runnableCommand("sort < in.txt > out.txt")).toBe(true)
  })

  test("an empty command has nothing to run", () => {
    expect(runnableCommand("")).toBe(false)
  })
})
