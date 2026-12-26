# Stage 2 independent disproof

Reviewed `b9686ef142cab62c23bc00cf819f2a8f74b699fe` with the pinned transport, Emacs 30.1 and Org 9.7.11. A byte-compiled scratch copy passed 16 ERT and 8 stdio tests. Additional probes used the stdio test client and zero-based UTF-16 positions.

All three audit findings survived. Counting the performance and CI proposals separately gives **4 survived, 1 disproved, 0 vetoed**. P1 and CI1 are local identifiers for 10wh.md and ci-wins.md.

## F1 (survived) Stale TODO settings after edits

`lsp-org-mode-method.el:126-168`

A full replacement might bypass the advertised incremental path. I also inserted `#+TODO: OPEN | CLOSED` and a newline at (0,0) above `* OPEN Task` using a zero-width range. Both changes left the hierarchical symbol `OPEN Task` at line 1, columns 2-11. Closing and reopening identical text produced `Task` at 7-11. Diagnostics ran after each change. Only a new buffer calls `--start-org-mode`. Both symbol formats share the title extraction in lsp-org-mode-subr.el:115-169.

Test directive addition and removal through didChange. Preserve startup suppression and local setup support covered by test/lsp-org-mode-tests.el:117-148. A second didOpen without close is unnecessary to establish this bug.

## F2 (survived) Definition misses a closed file's custom TODO heading

`lsp-org-mode-nav.el:117-155`

Open buffers intentionally take precedence (README.org:82-86). To rule out unsaved changes, I kept the F1 target bytes identical. From `[[file:dest.org::*Task]]` at (0,4), definition returned null on disk and line 1, columns 7-11 after didOpen. The disk branch enables Org before insertion. The live branch parses text initialized with its directives. The local file test in test/test_stdio.py:117-140 uses different contents and a plain disk heading.

Keep exact matching, open-buffer precedence and plain file links. Honor inline TODO declarations without enabling startup actions or additional file reads.

## F3 (survived) Title rename changes subtree export

`lsp-org-mode-nav.el:43-54,179-209 and lsp-org-mode-subr.el:120-127`

For `* Foo`, `[[Foo]]`, `** Child` on successive lines, rename at (0,2) accepted `COMMENT Bar` for columns 2-5 on both first lines. With both edits applied, prepareRename included the marker at 2-13 while documentSymbol named only `Bar`. Org ASCII body export included Child before and was empty after. Group 4 of org-complex-heading-regexp passes validation despite the semantic change. The rejection cases in test/test_stdio.py:97-114 and test/lsp-org-mode-tests.el:208-220 cover TODO but miss COMMENT.

Preserve existing comment status and title-only ranges. Check both directions, ordinary titles like Commentary, exact link destinations and separate CUSTOM_ID handling. Keep error -32602 for invalid renames.

## P1 (survived) Headline-only parsing for hierarchical symbols

`lsp-org-mode-subr.el:138-162`

The recursive walker consumes direct headlines and computes ends from buffer positions. Full result vectors matched on the stress fixture and on skipped levels, Unicode, priorities, tags, empty headings, COMMENT, custom TODO, properties, source blocks and missing final newline. Alternating order still cleared the threshold.

Limit the claim to hierarchical documentSymbol on the measured fixture. Verify parity across supported Org versions before adoption. Keep flat parent names, diagnostics, folding and navigation unchanged.

## CI1 (disproved) Cancel superseded workflow runs

`.github/workflows/ci.yml:3-22`

Push and pull_request each run six versions. Grouping by event leaves cross-event runs separate. The five sequential baseline runs measure no overlap. Six times 3.048267102 seconds estimates local aggregate work only. Same-event savings can be zero and cancellation drops earlier commit validation.

No verified CI win. Leave workflow and actions.lock unchanged. No evidence supports caching or timeout changes for normal execution.

## Measurement and safeguards

Repeated the 132,640-character fixture in 10wh.md after the equality warm-up, alternating AB and BA for ten pairs with collection before each call. The geometric mean was 14.7918x, the slowest ratio 6.9820x and the lower endpoint of the paired 95% log-ratio t interval 12.2170x. Raw nanoseconds are in disproof.json. This measures one query in a warm process. Transport and whole-suite savings remain unmeasured.

The Victim-Sleep Veto Rule leaves all waits intact. In test/test_stdio.py:153-162,189,232,319,353 the waits bound cleanup, read readiness or shutdown. None is an unconditional sleep. No test removal or dead-code purge qualifies. The CLI in lsp-org-mode.el registers handlers by constructed name, including no-op notifications. Preserve the launcher, all five provided features, registrations, response shapes, error codes and diagnostic notifications in api-surface.before.txt. No implementation or workflow changes.
