: "${STEPS_DIR:=/home/learner/lab/github-actions/steps}"

if [ -d "$STEPS_DIR" ]; then exit 0; fi

docker pull -q ubuntu:24.04 >/dev/null 2>&1

mkdir -p "$STEPS_DIR"
cd "$STEPS_DIR"
mkdir -p tools

git init -q -b main work
cd work
git config set user.name "J Lerner"
git config set user.email "jl@example.invalid"
mkdir -p .github/workflows .github/actions/greet extra src

cat > .github/workflows/shapes.yml <<'YMLEOF'
name: shapes
on: push
jobs:
  walk:
    runs-on: ubuntu-latest
    steps:
      - name: a step with a name
        run: echo "one"
      - run: echo "two"
      - id: third
        name: a step with an id as well
        run: echo "three in the job ${{ github.job }}"
      - name: a step of several lines
        run: |
          echo "four"
          echo "five"
      - name: make somewhere to stand
        run: mkdir -p inner
      - name: a step that stands somewhere else
        working-directory: inner
        run: echo "six in the directory $(basename $PWD)"
      - name: a step with another shell
        shell: sh
        run: echo "seven from the shell $(readlink /proc/$$/exe)"
YMLEOF

cat > .github/workflows/workspace.yml <<'YMLEOF'
name: workspace
on: push
jobs:
  look:
    runs-on: ubuntu-latest
    steps:
      - name: where a step stands
        run: |
          echo "the step runs in $(pwd)"
          echo "GITHUB_WORKSPACE is $GITHUB_WORKSPACE"
          echo "the workspace holds [$(ls -A | tr '\n' ' ')]"
          echo "the repository is at $(cd $GITHUB_WORKSPACE && git rev-parse --show-toplevel 2>&1 | tail -1)"
YMLEOF

cat > extra/noread.yml <<'YMLEOF'
name: noread
on: push
jobs:
  read:
    runs-on: ubuntu-latest
    steps:
      - name: read a file out of the repository
        run: cat src/app.js
YMLEOF

cat > .github/workflows/outputs.yml <<'YMLEOF'
name: outputs
on: push
jobs:
  pass:
    runs-on: ubuntu-latest
    steps:
      - id: write
        name: write two outputs
        run: |
          echo "fruit=plum" >> $GITHUB_OUTPUT
          {
            echo "note<<ENDNOTE"
            echo "the first line"
            echo "the second line"
            echo "ENDNOTE"
          } >> $GITHUB_OUTPUT
          echo "the file is $GITHUB_OUTPUT"
      - name: read them back
        run: |
          echo "fruit is ${{ steps.write.outputs.fruit }}"
          echo "note is ${{ steps.write.outputs.note }}"
      - name: ask for one that was never written
        run: echo "missing is [${{ steps.write.outputs.nothing }}]"
YMLEOF

cat > .github/workflows/envfile.yml <<'YMLEOF'
name: envfile
on: push
jobs:
  carry:
    runs-on: ubuntu-latest
    steps:
      - name: write a variable and read it in the same step
        run: |
          echo "COLOUR=violet" >> $GITHUB_ENV
          echo "the same step sees [${COLOUR:-nothing}]"
      - name: read it in the next step
        run: echo "the next step sees [$COLOUR] and [${{ env.COLOUR }}]"
YMLEOF

cat > .github/workflows/pathsum.yml <<'YMLEOF'
name: pathsum
on: push
jobs:
  add:
    runs-on: ubuntu-latest
    steps:
      - name: put a program on the path
        run: |
          mkdir -p $HOME/stepsbin
          printf '%s\n' '#!/bin/sh' 'echo the program ran' > $HOME/stepsbin/mytool
          chmod +x $HOME/stepsbin/mytool
          echo "$HOME/stepsbin" >> $GITHUB_PATH
      - name: call it by name
        run: mytool
      - name: write to the step summary
        run: |
          echo "the summary file is $GITHUB_STEP_SUMMARY"
          printf '%s\n' '## what this job did' '- put a program on the path' >> $GITHUB_STEP_SUMMARY
          echo "the summary now holds $(wc -l < $GITHUB_STEP_SUMMARY) lines"
YMLEOF

cat > .github/workflows/ctx.yml <<'YMLEOF'
name: ctx
on: push
env:
  SCOPE: workflow
  GREETING: hello
jobs:
  look:
    runs-on: ubuntu-latest
    env:
      SCOPE: job
    steps:
      - name: read the contexts
        env:
          SCOPE: step
        run: |
          echo "github.job is ${{ github.job }}"
          echo "github.workflow is ${{ github.workflow }}"
          echo "github.event_name is ${{ github.event_name }}"
          echo "github.actor is ${{ github.actor }}"
          echo "github.repository is ${{ github.repository }}"
          echo "runner.os is ${{ runner.os }}"
          echo "runner.arch is ${{ runner.arch }}"
          echo "env.GREETING is ${{ env.GREETING }}"
          echo "env.SCOPE is ${{ env.SCOPE }}"
          echo "job.status is ${{ job.status }}"
YMLEOF

cat > .github/workflows/chain.yml <<'YMLEOF'
name: chain
on: push
jobs:
  pick:
    runs-on: ubuntu-latest
    outputs:
      fruit: ${{ steps.p.outputs.fruit }}
      count: ${{ steps.p.outputs.count }}
    steps:
      - id: p
        name: choose something
        run: |
          echo "fruit=plum" >> $GITHUB_OUTPUT
          echo "count=3" >> $GITHUB_OUTPUT
      - name: say what was chosen
        run: echo "pick chose ${{ steps.p.outputs.fruit }}"
  use:
    needs: pick
    runs-on: ubuntu-latest
    steps:
      - name: read the other job's outputs
        run: echo "use got ${{ needs.pick.outputs.fruit }} times ${{ needs.pick.outputs.count }}"
      - name: read the other job's result
        run: echo "the result of pick was ${{ needs.pick.result }}"
YMLEOF

cat > .github/actions/greet/action.yml <<'YMLEOF'
name: greet
description: say hello to somebody and hand the greeting back
inputs:
  who:
    description: who to greet
    required: true
  loudly:
    description: whether to shout
    required: false
    default: "no"
outputs:
  said:
    description: the greeting this action produced
    value: ${{ steps.say.outputs.line }}
runs:
  using: composite
  steps:
    - id: say
      shell: bash
      run: |
        line="hello ${{ inputs.who }}"
        if [ "${{ inputs.loudly }}" = "yes" ]; then line=$(echo "$line" | tr 'a-z' 'A-Z'); fi
        echo "$line"
        echo "line=$line" >> $GITHUB_OUTPUT
    - name: a second step inside the action
      shell: bash
      run: echo "the action is finished"
YMLEOF

cat > .github/workflows/uses.yml <<'YMLEOF'
name: uses
on: push
jobs:
  call:
    runs-on: ubuntu-latest
    steps:
      - id: quiet
        name: call the local action
        uses: ./.github/actions/greet
        with:
          who: node1
      - id: loud
        name: call it again, louder
        uses: ./.github/actions/greet
        with:
          who: node1
          loudly: "yes"
      - name: read both outputs
        run: |
          echo "quietly it said ${{ steps.quiet.outputs.said }}"
          echo "loudly it said ${{ steps.loud.outputs.said }}"
YMLEOF

printf 'const fruit = "plum";\nconsole.log(fruit);\n' > src/app.js
printf 'the steps lab\n' > README.md

git add -A >/dev/null 2>&1
git -c user.name="J Lerner" -c user.email="jl@example.invalid" commit -qm "the steps lab" >/dev/null 2>&1

cat > "$STEPS_DIR/tools/record.sh" <<'SHEOF'
#!/bin/sh
# Run each workflow and record whether the feature it demonstrates worked on
# this runner. Every answer below comes from a run, not from a document.
set -u
D=$(cd "$(dirname "$0")/.." && pwd)
W=$D/work
L=$D/logs
mkdir -p "$L"
cd "$W" || exit 1

say() { printf '%s %s\n' "$1" "$2"; }

act push -W .github/workflows/outputs.yml > "$L/outputs.log" 2>&1
if grep -q "fruit is plum" "$L/outputs.log"; then o=yes; else o=no; fi

act push -W .github/workflows/envfile.yml > "$L/envfile.log" 2>&1
if grep -q "the next step sees .violet." "$L/envfile.log"; then e=yes; else e=no; fi

act push -W .github/workflows/pathsum.yml > "$L/pathsum.log" 2>&1
if grep -q "the program ran" "$L/pathsum.log"; then p=yes; else p=no; fi
if grep -q "summary now holds 2 lines" "$L/pathsum.log"; then s=yes; else s=no; fi

act push -W .github/workflows/chain.yml > "$L/chain.log" 2>&1
if grep -q "use got plum times 3" "$L/chain.log"; then j=yes; else j=no; fi

act push -W extra/noread.yml > "$L/noread.log" 2>&1
if grep -q "Job succeeded" "$L/noread.log"; then r=yes; else r=no; fi

act push -W .github/workflows/uses.yml > "$L/uses-host.log" 2>&1
if grep -q "quietly it said hello node1" "$L/uses-host.log"; then a=yes; else a=no; fi

act push -W .github/workflows/uses.yml -P ubuntu-latest=ubuntu:24.04 --pull=false --bind > "$L/uses-image.log" 2>&1
if grep -q "quietly it said hello node1" "$L/uses-image.log"; then b=yes; else b=no; fi

{
	say "step-outputs" "$o"
	say "env-file" "$e"
	say "path-file" "$p"
	say "step-summary" "$s"
	say "job-outputs" "$j"
	say "repository-files" "$r"
	say "local-action-here" "$a"
	say "local-action-bound" "$b"
} > "$D/record.txt"
cat "$D/record.txt"
SHEOF
chmod +x "$STEPS_DIR/tools/record.sh"
