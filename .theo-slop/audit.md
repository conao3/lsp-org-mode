# Stage 1 audit

Three reproducible correctness findings on Emacs 30.1 with Org 9.7.11. Verify F3 first because a title edit can suppress a whole subtree from export. No implementation or test changes.

## F1 Stale TODO keywords after document changes

`lsp-org-mode-method.el:126-168`

Open '* Task', then send a full didChange with '#+TODO: OPEN | CLOSED\n* OPEN Task\n'. Request flat document symbols and compare with a fresh open of that text.

The changed buffer reports 'OPEN Task' at line 1 columns 2-11. Fresh Org initialization gives 'Task' at 7-11. Only a new buffer runs start-org-mode.

Refresh affected Org settings when directives change, including replacement didOpen. Preserve startup suppression.

## F2 File definition depends on whether the target is open

`lsp-org-mode-nav.el:127-140`

Write '#+TODO: OPEN | CLOSED\n* OPEN Task\n' to a local .org file. Resolve ::*Task from a local URI before and after initializing Org on the populated text.

The disk lookup returned nil. The populated Org buffer resolved line 1 columns 7-11. The disk path enables Org on empty text and misses the keyword.

Honor in-buffer TODO keywords during disk lookup while preserving the restriction on startup processing.

## F3 Rename can comment out an entire subtree

`lsp-org-mode-nav.el:179-209 and lsp-org-mode-subr.el:120-127`

In '* Foo\n[[Foo]]\n', rename at line 0 column 2 to 'COMMENT Bar'. Parse the resulting heading.

Rename accepted both edits. Org sets :commentedp to t and reports the name 'Bar' with selection columns 2-13. The regex includes COMMENT in the editable title. This changes export behavior and can also remove an existing comment marker.

Keep the Org comment marker outside the editable title and reject replacements that change comment status.

## Purge review

Reviewed the five project Lisp files, launcher, checkdoc driver, 16 ERT cases and eight stdio cases. No confirmed dead code, duplicate or vacuous test, or unnecessary sleep. Registered no-op handlers accept protocol messages. ERT checks table buffer immutability while stdio checks the serialized edit. The select and cleanup deadlines bound I/O and process waits. No victim sleeps flagged.
