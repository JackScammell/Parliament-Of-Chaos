# Lexicon

One word for one thing. People and agents use these words.

| Term | Meaning | Do not say |
|---|---|---|
| angle | One point of view that a council reviewer takes on a plan or a diff; the words are in `review-contract.md`. | perspective, lens |
| bot round | One pass of the review bot over a pull request, followed by the quest's triage and fixes; see `docs/quest.md`. | bot cycle |
| builder | The specialist agent that writes the change in a worktree; the build contract gives the builder for each kind of change. | coder |
| charter | The file `.github/charter.yml` on the base branch: the rules of one repository for `/chaos:quest`. | config, settings file |
| council | The general-purpose reviewers that each take one angle; see `review-contract.md`. | review trio |
| decisions comment | The comment on an issue that holds the person's answers to the open points, marked on its first line; see `docs/quest.md`. | answers comment |
| fixer | The builder in its role of fixing findings after a review. | patcher |
| floor | The reviewers that always run on a panel and are never dropped; see `fan-out-policy.md`. | minimum panel |
| grumpy reviewer | One reviewer agent of the parliament panel, with its own domain. | nitpicker |
| inquisition | The step before a plan, in which the quest asks the person the open points of the issue; see `docs/quest.md`. | interview, Q&A step |
| issue folder | The private folder of one quest under the work directory; it holds `issue.json`, `brief.md`, the plan and the reviews. | work folder, scratch folder |
| known limit | A finding that the reviewers accept and the pull request lists under Risks. | known issue, accepted risk |
| lexicon | This file: the terms of the repository, one word for each thing. | glossary, dictionary |
| loop rule | The rule that decides when a review loop stops; see `docs/quest.md`. | stop rule for reviews |
| moot | The weekly review of the quest logs of closed issues. | weekly report |
| panel | The set of grumpy reviewers chosen for one review; see `review-contract.md`. | review team |
| parliament | The panel of grumpy reviewers in a review loop. | review board |
| quest | One issue taken from plan to pull request by `/chaos:quest`. | job, task run |
| quest log | The comment of numbers and fixed codes that a quest posts on its issue at the end; see `docs/quest.md`. | run report |
| review bot | The bot that reviews a pull request on GitHub; the charter names how its verdict is read. | CI reviewer |
| scroll | The list of steps that the trial scribe writes for the tester to follow in the running app; see `docs/trial.md`. | test script |
| specialist | An agent for one kind of work, for example the builder of docs or of backend code. | expert agent |
| trial | The proof run before review: the repository checks, then the scroll in the running app; see `docs/trial.md`. | smoke test |
