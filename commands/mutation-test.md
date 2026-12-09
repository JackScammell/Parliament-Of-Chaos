---
description: Evaluate test quality by introducing code mutations and checking if tests catch them
effort: high
context: fork
background: false
argument-hint: "[<path>] [--changed] [--limit <n>]"
---

# Mutation Test

Evaluate whether your tests actually catch bugs. Introduces small, systematic mutations into source code and checks if the test suite detects them. Surviving mutations reveal weak or missing assertions.

## Usage

```
/mutation-test [<path>] [--changed] [--limit <n>]
```

**Examples**:
```
/mutation-test src/services/auth.ts       # Mutate a specific file
/mutation-test --changed                   # Mutate only recently changed files
/mutation-test src/utils/ --limit 10       # Limit to 10 mutations per file
```

## Options

- `<path>` (optional): File or directory to target
- `--changed` (optional): Only mutate files changed since last commit
- `--limit` (optional): Maximum mutations per file (default: 20)

## Process

The command makes every mutation in a temporary copy of the project. It never edits the files in your working folder. It does add a temporary worktree record in your `.git` folder, and removes it in step 7. If a run is interrupted, the copy and that record can remain (see Notes).

**Rule:** never run `git checkout`, `git restore`, `git stash` or `git reset` in your working folder. These commands can delete edits that you have not committed.

Run every git command below from the repository root (`top=$(git rev-parse --show-toplevel)`). Target paths are relative to that root.

1. **Select Targets**
   - If `--changed`, use git diff to find modified files
   - Otherwise, use provided path or scan src/ for source files
   - Skip test files, config files, and generated code

2. **Preflight**
   - Confirm that the folder is a git repository: `git rev-parse --show-toplevel`. If not, stop and say: "`/mutation-test` needs a git repository."
   - Confirm that the repository has at least one commit: `git rev-parse --verify HEAD`. If not, stop and say: "`/mutation-test` needs at least one commit."
   - Record the "before" snapshot of your working folder:
     - `git status --porcelain=v1 -z --untracked-files=all`
     - `git hash-object <file>` for each target file
   - The snapshot covers tracked files and the new files that git does not ignore. It does not cover files that git ignores, for example caches and build output.

3. **Make the temporary copy**
   ```bash
   #!/usr/bin/env bash
   set -euo pipefail
   top=$(git rev-parse --show-toplevel)
   tmp=$(mktemp -d "${TMPDIR:-/tmp}/mutation-test.XXXXXX")
   echo "copy: $tmp/wt"
   # If any later line fails, remove the half-built copy before the shell exits.
   # The trap uses the same path check as step 7, so it never removes an unexpected path.
   trap 'rc=$?; if [ "$rc" -ne 0 ]; then
           case "${tmp:-}" in
             /*/mutation-test.??????)
               echo "Could not make the copy. Removing $tmp." >&2
               git -C "$top" worktree remove --force "$tmp/wt" 2>/dev/null || true
               rm -rf -- "$tmp" ;;
             *) echo "Could not make the copy. Did not remove the unexpected path: ${tmp:-<unset>}" >&2 ;;
           esac
           git -C "$top" worktree prune
         fi' EXIT
   git -C "$top" worktree add --detach "$tmp/wt" HEAD
   # Bring your uncommitted edits to tracked files (staged and unstaged). Skip when the diff is empty.
   # Submodule changes are not brought: the copy does not check out submodules.
   git -C "$top" diff --binary --ignore-submodules=all HEAD > "$tmp/edits.patch"
   if [ -s "$tmp/edits.patch" ] && ! git -C "$tmp/wt" apply --binary "$tmp/edits.patch"; then
     echo "Could not apply your uncommitted edits to the copy." >&2; exit 1
   fi
   # Copy every new file that git does not ignore, at the same relative path.
   # -P keeps a symbolic link as a link. It does not copy the file that the link points to.
   git -C "$top" ls-files --others --exclude-standard -z |
     while IFS= read -r -d '' f; do
       mkdir -p "$tmp/wt/$(dirname "$f")" && cp -pP "$top/$f" "$tmp/wt/$f" || exit 1
     done
   # Link installed dependency folders that git ignores, so that the tests can run in the copy.
   for d in node_modules .venv venv vendor; do
     if [ -d "$top/$d" ] && git -C "$top" check-ignore -q "$d"; then
       # An editable install in a virtual environment imports your project from $top, not from the copy.
       if [ "$d" != node_modules ] && [ "$d" != vendor ] &&
          grep -lsqF "$top" "$top/$d"/lib/python*/site-packages/*.pth \
            "$top/$d"/lib/python*/site-packages/__editable__* \
            "$top/$d"/Lib/site-packages/*.pth "$top/$d"/Lib/site-packages/__editable__*; then
         echo "not linked: $d (editable install of your working folder)"; continue
       fi
       ln -s "$top/$d" "$tmp/wt/$d"; echo "linked: $d"
     fi
   done
   ```
   - Each shell call starts fresh. Note the literal values of `$top` and `$tmp`, and use them in every later step.
   - Copy all new files, not only the target files. New test files and new helper files must be in the copy, or the score is wrong.
   - The dependency folders are links to the folders in your working folder, not copies. The command does not mutate them. A test run that writes into them (for example a cache) changes them in your working folder too. Name each linked folder in the report.
   - The script does not link a virtual environment that has an editable install of your project (for example the `uv sync` default, or `pip install -e .`). That install loads your project from your working folder, so the tests would not see the mutations. The baseline run then fails in the copy, and step 4 offers the install route.
   - The editable-install check is best effort. It finds only an install that records the literal `$top` path. It misses a symbolic-link path, a relative path or a `lib64` layout. Thus the canary check in step 4 is not optional.
   - If the script fails, it removes the copy itself. Stop, and show the error. Never continue in your working folder.

4. **Baseline run**
   - Run the test suite once in `$tmp/wt`, with no mutations.
   - If the tests do not pass there, a likely cause is a file that git ignores and that step 3 did not link, for example build output or a dependency folder with a different name.
     1. Show the failure. Ask the user if the command can install the dependencies in the copy.
     2. If the user agrees, remove each link from step 3 with `rm -- "$tmp/wt/<folder>"`. Do not use `-r`, and do not add a `/` at the end: `rm -rf "$tmp/wt/node_modules/"` follows the link and deletes your real folder. Then run the project's install command for its lock file in `$tmp/wt`, for example `npm ci`, `pnpm install --frozen-lockfile`, `uv sync` or `poetry install`.
     3. Run the baseline once more. If the tests still fail, or the user does not agree, remove the copy (step 7) and stop.
   - Do not fall back to your working folder.

   **Canary check.** A passing baseline does not prove that the tests run the code in the copy. An editable install or a workspace link (for example in `node_modules`) can load your project from your working folder. Then every mutant survives, with no warning. Before step 5, do this check once for each target file:
     1. Save the original file outside the copy: `mkdir -p "$tmp/orig/$(dirname "$f")" && cp -p "$tmp/wt/$f" "$tmp/orig/$f"`. Step 6 uses the same saved copy. Then add one line at the top of `$tmp/wt/$f` that fails as soon as the file loads, for example `raise RuntimeError("mutation-test canary")` in Python or `throw new Error("mutation-test canary");` in JavaScript.
     2. Run the tests for that file in `$tmp/wt`. Put the file back from the saved copy: `cp -p "$tmp/orig/$f" "$tmp/wt/$f"`. Put it back before you stop for any reason, also when the test run fails or is interrupted. Otherwise the canary line stays in the copy and a later run gives a wrong score.
     3. If the tests fail, the copy runs its own code. Continue.
     4. If the tests still pass, find where the tests load the file from, for example `python -c "import pkg; print(pkg.__file__)"` or `node -p "require.resolve('pkg')"`.
        - If the path is in your working folder, stop. Say: "The tests in the temporary copy load your project from your working folder, so the mutation score would be wrong." Then offer the install route from the list above.
        - If no test loads the file, do not mutate it. Name it in the report as "not loaded by any test".

5. **Generate Mutations**
   - Negate conditionals (`if (x > 0)` → `if (x <= 0)`)
   - Swap operators (`+` → `-`, `&&` → `||`, `==` → `!=`)
   - Remove return statements (return void instead)
   - Change boundary values (`>` → `>=`, `< n` → `< n+1`)
   - Remove method calls (especially side effects)
   - Swap true/false literals

6. **Execute Per Mutation** (every path is under `$tmp/wt`)
   - Before the first mutation of a file, save its original bytes once: `mkdir -p "$tmp/orig/$(dirname "$f")" && cp -p "$tmp/wt/$f" "$tmp/orig/$f"`. The saved copy is outside `$tmp/wt`, so test discovery and linters do not see it.
   - Apply one mutation at a time to `$tmp/wt/$f`
   - Stop stale compiled caches from hiding a mutation. A mutant often has the same size as the original and the same timestamp to the second. For Python, run every test command in the copy with `PYTHONDONTWRITEBYTECODE=1`, and delete any `__pycache__` folders in the copy before the first mutation.
   - Run the relevant test suite in `$tmp/wt`
   - Record: mutation killed (test failed) or survived (tests still pass)
   - Put the file back from the saved copy: `cp -p "$tmp/orig/$f" "$tmp/wt/$f"`. Do not use git to put files back.

7. **Remove the copy and check your working folder**
   ```bash
   #!/usr/bin/env bash
   # Use the literal values. mktemp makes paths with no quote characters.
   top='<literal $top from step 3>'
   tmp='<literal $tmp from step 3>'
   # Refuse to delete anything that is not a folder that step 3 made.
   case "$tmp" in /*) ;; *) echo "Refusing to remove '$tmp': not an absolute path." >&2; exit 1 ;; esac
   case "${tmp##*/}" in mutation-test.??????) ;; *) echo "Refusing to remove '$tmp': not a mutation-test folder." >&2; exit 1 ;; esac
   if [ -d "$tmp/wt" ]; then git -C "$top" worktree remove --force "$tmp/wt"; fi
   rm -rf -- "$tmp"
   git -C "$top" worktree prune
   ```
   - If the check refuses the path, do not remove anything. Tell the user the path, and stop.
   - Record the "after" snapshot with the same two parts as step 2: `git status --porcelain=v1 -z --untracked-files=all` and `git hash-object` of each target file.
   - Compare each part with the "before" snapshot. If a part differs, name the files in the report. Say that the command did not mean to change them.

8. **Report Results**
   - Mutation score: killed / total mutations
   - List surviving mutants with location and type
   - Prioritise by risk: mutations in auth/payment/data code ranked higher
   - Add one line: "Ran in a temporary copy at `<path>` (now removed). Tracked files and new files that git does not ignore did not change in your working folder." If step 7 found a difference, replace this line with the list of changed files.
   - If step 3 linked dependency folders, add one line that names them: "Linked from your working folder: `<folders>`. The test runs could write to these."

## Output

```markdown
# Mutation Test Report

Ran in a temporary copy at `/tmp/mutation-test.Ab12Cd/wt` (now removed). Tracked files and new files that git does not ignore did not change in your working folder.

**Files tested**: 3
**Mutations generated**: 45
**Mutations killed**: 38 (84%)
**Mutations survived**: 7 (16%)

## Surviving Mutants (ranked by risk)
| # | File | Line | Mutation | Risk |
|---|------|------|----------|------|
| 1 | auth.ts:42 | Negated `isExpired` check | Critical |
| 2 | payment.ts:78 | Removed `validateAmount()` call | Critical |
| 3 | utils.ts:15 | Swapped `>` to `>=` | Low |

## Recommendation
Tests miss critical auth and payment edge cases. Run `/generate-tests auth.ts payment.ts` to fill gaps.
```

## Notes

- Makes every mutation in a temporary git worktree under your temp folder. The command makes the copy from your current commit, plus your uncommitted edits and the new files that git does not ignore. It does not edit the files in your working folder. The worktree adds a record in your `.git` folder until step 7 removes it.
- The before and after check covers tracked files and new files that git does not ignore. It cannot see changes to files that git ignores, for example a cache in a linked dependency folder.
- Submodules are not copied. Uncommitted changes inside a submodule are not in the copy.
- Never runs `git checkout`, `git restore`, `git stash` or `git reset` in your working folder.
- If a run stops part way, the temporary copy can remain. Remove it with `git worktree remove --force <path>`, with the path that the report names. Then run `git worktree prune`.
- The command links `node_modules`, `.venv`, `venv` and `vendor` from your working folder when git ignores them. If the tests need other ignored files, the baseline run in the copy can fail. The command then asks to install the dependencies in the copy, or stops. It does not fall back to your working folder.
- Limit: a linked dependency folder can load your project from your working folder, not from the copy. Examples are an editable Python install and a JavaScript workspace link. Step 3 does not link a virtual environment with an editable install. The canary check in step 4 catches the other cases, and stops before the mutations.
- Slow by nature (one test run per mutation) — use `--limit` and `--changed` for practical runtimes
- A mutation score below 70% suggests significant test quality gaps
- Pairs with `/generate-tests` to fix surviving mutants
