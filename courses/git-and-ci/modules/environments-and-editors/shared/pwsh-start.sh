# A clone with an upstream, an ignore rule, a file to rename and a supplied
# set of PowerShell scripts under tools/ that are there to be read rather
# than run: nothing in this sandbox can execute them.
# PWSH_DIR is the working folder; origin.git is bare and work is the clone.
set -eu
: "${PWSH_DIR:=/home/learner/lab/environments-and-editors/pwsh}"
if [ -d "$PWSH_DIR" ]; then
  exit 0
fi
mkdir -p "$PWSH_DIR"
cd "$PWSH_DIR"

c() {
  GIT_AUTHOR_NAME="J Lerner" GIT_AUTHOR_EMAIL=jl@example.invalid GIT_AUTHOR_DATE="$1" \
  GIT_COMMITTER_NAME="J Lerner" GIT_COMMITTER_EMAIL=jl@example.invalid GIT_COMMITTER_DATE="$1" \
    git commit -q -m "$2"
}

git init -q --bare -b main origin.git

git init -q -b main seed
cd seed
git config set user.name "J Lerner"
git config set user.email jl@example.invalid
printf 'alpha\nbeta\ngamma\n' > core.txt
printf 'the old name\n' > oldname.txt
printf '*.log\n' > .gitignore
mkdir tools

cat > tools/Get-GitStatus.ps1 <<'PS1'
# A trimmed stand-in for the parser inside posh-git. It is here to be read.
# Nothing in this sandbox can run it; the Git half of it runs everywhere.
function Get-GitStatus {
    $lines = (& git status --porcelain=v2 --branch -z) -split "`0"
    $status = [ordered]@{
        Branch = ''; Upstream = ''; Ahead = 0; Behind = 0
        Staged = 0; Modified = 0; Untracked = 0; Unmerged = 0
    }
    for ($i = 0; $i -lt $lines.Count; $i++) {
        switch -regex ($lines[$i]) {
            '^# branch\.head (.+)$'         { $status.Branch   = $Matches[1] }
            '^# branch\.upstream (.+)$'     { $status.Upstream = $Matches[1] }
            '^# branch\.ab \+(\d+) -(\d+)$' { $status.Ahead  = [int]$Matches[1]
                                              $status.Behind = [int]$Matches[2] }
            '^1 (.)(.) '                    { if ($Matches[1] -ne '.') { $status.Staged++ }
                                              if ($Matches[2] -ne '.') { $status.Modified++ } }
            '^2 '                           { $status.Staged++; $i++ }
            '^u '                           { $status.Unmerged++ }
            '^\? '                          { $status.Untracked++ }
        }
    }
    [pscustomobject]$status
}
PS1

cat > tools/Write-GitPrompt.ps1 <<'PS1'
# The posh-git idea in a dozen lines: a prompt function that calls the
# parser and writes a summary. Read it; the sandbox cannot run it.
. $PSScriptRoot/Get-GitStatus.ps1

function prompt {
    $here = (Get-Location).Path
    $s = Get-GitStatus
    if (-not $s.Branch) { return "$here> " }
    Write-Host "$here " -NoNewline
    Write-Host "[$($s.Branch)" -NoNewline -ForegroundColor Cyan
    if ($s.Ahead)    { Write-Host " +$($s.Ahead)"  -NoNewline -ForegroundColor Green }
    if ($s.Behind)   { Write-Host " -$($s.Behind)" -NoNewline -ForegroundColor Red }
    if ($s.Staged)   { Write-Host ' +' -NoNewline -ForegroundColor Green }
    if ($s.Modified) { Write-Host ' *' -NoNewline -ForegroundColor Yellow }
    if ($s.Untracked){ Write-Host ' ?' -NoNewline -ForegroundColor DarkGray }
    Write-Host ']' -NoNewline -ForegroundColor Cyan
    return '> '
}
PS1

cat > tools/Test-Clean.ps1 <<'PS1'
# Why a PowerShell script asks $LASTEXITCODE and not $? : the answer Git
# gives is a number in the exit status, and only $LASTEXITCODE carries the
# number. $? is a boolean, true or false, with the detail thrown away.
& git diff --quiet
switch ($LASTEXITCODE) {
    0       { 'clean' }
    1       { 'dirty' }
    default { throw "git diff failed with $LASTEXITCODE" }
}
PS1

git add core.txt oldname.txt .gitignore tools
c "2026-10-07T09:00:00Z" "the first import"
git remote add origin "$PWSH_DIR/origin.git"
git push -q -u origin main
printf 'delta\n' >> core.txt
git add core.txt
c "2026-10-08T09:00:00Z" "a fourth line"
git push -q origin main

cd "$PWSH_DIR"
git clone -q origin.git work
cd work
git config set user.name "J Lerner"
git config set user.email jl@example.invalid
