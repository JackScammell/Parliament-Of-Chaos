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

The command makes every mutation in a temporary copy of the project. It never changes your working folder.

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

3. **Make the temporary copy**
   ```bash
   set -e
   top=$(git rev-parse --show-toplevel)
   tmp=$(mktemp -d "${TMPDIR:-/tmp}/mutation-test.XXXXXX")
   echo "copy: $tmp/wt"
   git -C "$top" worktree add --detach "$tmp/wt" HEAD
   # Bring your uncommitted edits to tracked files (staged and unstaged). Skip when the diff is empty.
   git -C "$top" diff --binary HEAD > "$tmp/edits.patch"
   if [ -s "$tmp/edits.patch" ]; then git -C "$tmp/wt" apply --binary "$tmp/edits.patch"; fi
   # Copy every new file that git does not ignore, at the same relative path.
   git -C "$top" ls-files --others --exclude-standard -z |
     while IFS= read -r -d '' f; do
       mkdir -p "$tmp/wt/$(dirname "$f")" && cp -p "$top/$f" "$tmp/wt/$f" || exit 1
     done
   ```
   - Each shell call starts fresh. Note the literal values of `$top` and `$tmp`, and use them in every later step.
   - Copy all new files, not only the target files. New test files and new helper files must be in the copy, or the score is wrong.
   - If any step fails, remove the copy (step 7) and stop. Never continue in your working folder.

4. **Baseline run**
   - Run the test suite once in `$tmp/wt`, with no mutations.
   - If the tests do not pass there, remove the copy (step 7) and stop. Say: "The tests fail in the temporary copy. A likely cause is files that git ignores, for example installed packages or a virtual environment."
   - Do not fall back to your working folder.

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
   git -C "$top" worktree remove --force "$tmp/wt"
   rm -rf "$tmp"
   git -C "$top" worktree prune
   ```
   - Record the "after" snapshot with the same two parts as step 2: `git status --porcelain=v1 -z --untracked-files=all` and `git hash-object` of each target file.
   - Compare each part with the "before" snapshot. If a part differs, name the files in the report. Say that the command did not mean to change them.

8. **Report Results**
   - Mutation score: killed / total mutations
   - List surviving mutants with location and type
   - Prioritise by risk: mutations in auth/payment/data code ranked higher
   - Add one line: "Ran in a temporary copy at `<path>` (now removed); your working folder was not changed." If step 7 found a difference, replace this line with the list of changed files.

## Output

```markdown
# Mutation Test Report

Ran in a temporary copy at `/tmp/mutation-test.Ab12Cd/wt` (now removed); your working folder was not changed.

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

- Makes every mutation in a temporary git worktree under your temp folder. The command makes the copy from your current commit, plus your uncommitted edits and the new files that git does not ignore. Your working folder is never changed.
- Never runs `git checkout`, `git restore`, `git stash` or `git reset` in your working folder.
- If a run stops part way, the temporary copy can remain. Remove it with `git worktree remove --force <path>`, with the path that the report names. Then run `git worktree prune`.
- If the tests need files that git ignores (for example installed packages), the baseline run in the copy can fail. The command then stops and tells you. It does not fall back to your working folder.
- Slow by nature (one test run per mutation) — use `--limit` and `--changed` for practical runtimes
- A mutation score below 70% suggests significant test quality gaps
- Pairs with `/generate-tests` to fix surviving mutants
