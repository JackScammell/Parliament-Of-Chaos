- **Shared text rules and source tests (#329).** `src/shared/textrules.py` holds the text rules of the ward and
  notes scripts. The source-reader tests have their own file, and the quest harness reads source with `maskJs` only.
- **Numbers in the docs are checked (#329).** The new conformance check `doc-numbers` finds an old command count or
  reviewer turn limit. Most copies of the turn limit are gone.
