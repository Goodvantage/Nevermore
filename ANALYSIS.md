# Nevermore analysis and backlog

A curated backlog of verified findings and ready-to-build ideas for
Nevermore, written for the next person or model who picks up work. Each
entry says where the problem lives, what to change, and how to know it
worked.

- **Baseline:** `main` at `94b60cb` (v0.3.3), reviewed 1 December 2026.
- **Consolidated:** 1 December 2026 from the original audit, the
  2026-11-23 deep-model pass and the 2026-12-01 passes (sections 2, 6-9).
  Work that has merged is indexed by pull request in Appendix A. The open
  backlog is section 1; sections 2-9 are the pass record, questions,
  rejected ideas and working notes.
- **Third concurrent pass:** `bad-eel-mine` produced PRs #211, #222, #227
  and #236, all merged; its record is section 8.
- **Second sweep of the same day:** a concurrent `bad-eel` pass produced
  PRs #218, #228, #230, #237 and #238 and bounded LongCat 2.5 audits of the
  session/realtime lifecycle and transcript window. Its record is section
  2.5; its baseline checks were 414 tests / 34 suites and a zero-failure
  `--demo --self-check`.
- **Opus 5.5 pass (opus55 branches):** a visual walkthrough of the demo in
  three themes plus six read-only code reviews of `94b60cb`, done while
  `main` was at `844350a`/`b1a999d`. It produced 15 pull requests (#217 to
  #244: 14 from its plan plus #244, which repairs `main`'s Release build;
  all open, none merged), new
  and merged backlog entries tagged "(opus55 ...)", and a status re-check
  of the older entries that removed done items from section 1. Its record
  is section 9.
- **Tags:** `[V]` verified in code, on screen or by a test. `[H]` cited
  code supports it, not traced end to end. `[P]` plausible, needs a closer
  look before building.
- **How to start:** section 1.1 ranks the work. Read the smallest entry
  that fits the area you are in, then check its acceptance before push.
- **Reference map for older notes:** before this consolidation the backlog
  was sections 2-10 and the record was sections 1-15. Those notes now live
  as follows: old sections 2-10 are consolidated into section 1; old section
  1 is Appendix A; old section 11 is section 3; old section 12 is section 4;
  old section 13 is Appendix B; old section 14 is section 5; old section 15
  is Appendix C. References inside the appendices keep their original
  numbers.

## Contents

1. Shovel-ready backlog
2. 2026-12-01 passes (bad-eel)
3. Questions for the owner
4. Checked and rejected
5. Working notes for whoever picks this up
6. 2026-12-01 pass (bad-eel review)
7. 2026-12-01 pass (bad-eel implementation)
8. 2026-12-01 pass (bad-eel-mine)
9. 2026-12-01 pass (Opus 5.5, opus55 branches)
Appendix A. Pull requests from the reviews
Appendix B. Validation record
Appendix C. Deep-model pass of 2026-11-23 (consolidated findings)

---

# 1. Shovel-ready backlog

## 1.1 Top priorities

1. **Skip the transcript rebuild when nothing it shows changed.** Every
   session change re-reads up to 5,000 rows and rebuilds the transcript in
   every open window. Give `AccountSession` a per-channel content version
   and have `ConversationWindow.render()` return early when it is
   unchanged. Acceptance: count `render()` calls per incoming message in a
   self-check with the demo wire; target one. See 1.3.
2. **Stop site-wide events and reconnect failures from reconciling.** Every
   non-presence socket event runs `notify()` and a full reconciliation
   pass, and the org-wide `doctype:Raven User` room carries one event per
   message in every regular channel on the site, joined or not; each failed
   reconnect does the same every 5 s or less. Classify events first, drop
   org-room events for channels that are not member rows, and notify on
   `error`/`disconnect` only when `realtimeLive` changes. Acceptance: 20
   org-room events for a non-member channel cost 0 RPCs and 0 posts. See
   1.3 (opus55 A2).
3. **Recover from a failed transcript load in the same pane.** A cached
   read failure after switching conversations keeps the previous rows under
   a new title and leaves viewport tracking suspended. Preserve
   same-channel text on a background refresh failure, clear foreign rows
   on failed navigation, release the updating state, and offer Retry
   against the current navigation generation. Start with a deterministic
   read-failure fixture. `ConversationWindow.swift` render path (the
   render catch at :1475-1483 and the load catch at :1091 on `94b60cb` set
   only the status); `TranscriptViewportKeeper.swift` press retention.
4. **Treat a lost sign-in as signed out, not as revoked access.** After a
   permanent refresh failure the client sends requests as Guest, and
   `load()` and `flush()` read the resulting 401/403/`.unauthorized` as a
   revocation: cached history, queued read receipts and projections are
   deleted and queued sends turn Rejected. Route `.unauthorized`/401 to an
   account-level sign-in state with no purge. See 1.2 (opus55 A4).
5. **Open conversations at the first unread message.** `select()` sets
   `isFollowing = anchor == nil` (ConversationWindow.swift:1079 on
   `94b60cb`), so the first render scrolls to the newest and marks the
   bottom read. When the read position has a first unread above the
   viewport, anchor the load there; `get_messages` takes
   `anchor_to_unread`. Acceptance: self-checks for 30 and 800 unread
   messages. See `TranscriptReadPosition.swift`.
6. **Notification actions.** Register a category with Reply
   (`UNTextInputNotificationAction`) and Mark Read. The reply must go
   through the durable outbox, not a direct RPC. Previews are already
   implemented; sound and a denied-permission state are not.
7. **Failed sends retry only while Nevermore is frontmost.** The
   reconciliation worker flushes the outbox only `if NSApp.isActive`
   (Session.swift:613 on `94b60cb`; no per-operation backoff). Ask the
   owner (section 3, question 1) before changing the gate; if it was not
   deliberate, flush after every successful reconciliation with
   per-operation backoff.
8. **Typing indicators.** Opt-in, receive-only. Raven emits
   `raven_channel_typers`; `RavenRealtime` documents the name but has no
   emit API. Handle typers before the reconciliation fall-through, or a
   typing burst costs a refresh and a render in every window. See 1.6.
9. **Add message destinations to Open Conversation.** The chooser opens a
   conversation but cannot start a new person or channel from the same
   sheet. Reuse the search criteria parser and the anchor route.
10. **Visual sweep 1.** One radius ladder, themed sidebar selection,
    theme-aware chips and day pill, integral font sizes. See 1.7.
11. **A Mark All Read command in the Message menu.** The Inbox-wide
    `mark_all_notifications_read` works from any window; a conversation or
    account scope does not. Add Message > Mark All Read with a clear scope.
12. **Render-path costs that scale with scrolling.** `visibleAnchor`
    computes `rect(for:)` for every loaded message on every non-following
    render (ConversationWindow.swift:1246-1257 on `94b60cb`).
    Binary-search `messageRanges` against the old bounds. See 1.3.

## 1.2 Correctness and state

- **Bodies are cut at 4,096 characters without a mark.** Plain-text
  fallback and system events use `String(prefix(4096))`; Copy Transcript
  uses the full text, so display and copy disagree. Render the full text,
  or truncate with an ellipsis and a Show Full Message control. Check a
  5,000-character message. (`ConversationWindow.swift` plain fallback,
  :1324 and :1354 on `94b60cb`.)
- **Re-login keeps the old account fields.** `reauthenticate` updates only
  the client ID and tokens; `displayName`, `siteName` and `timezone` stay
  and the timestamp formatter is not rebuilt, so a renamed site keeps
  sending the old `X-Frappe-Site-Name`. (`Session.swift` reauthenticate,
  :426-433 on `94b60cb`; the formatter is fixed at :241.)
- **A partly failed account removal leaves a stopped session.** Signing in
  again says "Account removal is still in progress", which never resolves
  until relaunch. The stopped account also disappears from Settings ▸
  Accounts and the account picker, so there is no retry before relaunch.
  (`App.swift` add/remove, :262 on `94b60cb`.)
- **`ensureRealtime()` reads the Keychain synchronously on the main actor**
  on every reconcile pass and socket error (Session.swift:557, :576 on
  `94b60cb`), which A2 (1.3) makes routine. Move it off the main actor or
  cache the decision.
- **A cancelled caller drops freshly granted OAuth tokens.** After the
  single-flight grant answers, `!Task.isCancelled` discards the fresh token
  without persisting; if the server rotated the refresh token, the next
  call fails `invalid_grant`. Persist before the cancellation check.
  (`RavenClient.swift`, :409 on `94b60cb`.) The socket's stale bearer is
  now rebuilt after the next refresh or error.
- **Sign-in rejects loopback HTTP and subpath installs.** `Onboarding`
  uses `SiteOrigin.normalize` with `allowLocalHTTP: false`
  (Onboarding.swift:88, 126 on `94b60cb`) although the error text promises
  local development and the performance harness accepts loopback.
- **One revoked channel purges every thumbnail and decoded GIF.**
  `Session` runs `thumbnails.removeAll()` and `forgetAnimatedImages()` on
  any revocation (Session.swift:516, :677 on `94b60cb`), causing a
  re-download storm for unrelated conversations. Scope eviction to the
  withdrawn channels' message IDs.
- **A sustained realtime burst can delay notification delivery.** The
  reconciliation worker drains `notificationChannels` only after the
  `while reconcileRequested` loop exits, and every socket event re-arms it.
  Since #129 removed the ten-channel cap this delays rather than drops,
  and A2 (1.3) makes such bursts routine. Drain pending notifications
  before re-looping, or deliver from a separate task with a deadline.
  (`Session.swift` requestReconciliation.)
- **`message_deleted` durability is fire-and-forget.** `Session.event`
  spawns an unawaited `store.deleteMessages` task (Session.swift:581 on
  `94b60cb`); quitting in that window loses the deletion and the row
  reappears on the next launch. Record the deletion before spawning, or
  await it during the stop drain.
- **"Who Has Read This?" is unbounded.** `get_message_readers` names every
  reader in a modal. Cap the list (50 is plenty) and append "and N more",
  keeping the watermark caveat. (`ConversationActions.swift` readers.)
- **Search footer counters survive a revocation.** `SearchFeed.restrict()`
  filters the three loaded arrays but leaves `serverHits`, `cacheOnly` and
  `indexErrors`, so the footer can claim the best 100 matches for a smaller
  set. Recompute them from the filtered results. (SearchFeed.swift:149-167
  on `94b60cb`.)
- **One revoked channel purges every projection.**
  `Store.removeRevokedChannels` and `withdrawHistory` run
  `DELETE FROM projections` with no key filter, so one private revocation
  drops the Saved/Threads/Files snapshots account-wide. Scope the delete to
  the withdrawn keys. (`Store.swift`, :697 and :710 on `94b60cb`.)

The entries below come from the 2026-12-01 Opus 5.5 pass (section 9);
their line numbers refer to `94b60cb` unless they say `main`.

- **A lost sign-in is treated as revocation (opus55 A4).** `[V]` On a
  permanent grant failure `refreshTokens` sets `tokens = nil`, deletes the
  Keychain item and throws `.unauthorized` (RavenClient.swift:416-419);
  afterwards `accessToken()` returns nil and `perform` sends requests with
  no Authorization header, as Guest (:384, :332). A missing Keychain item
  at launch does the same (Session.swift:246). `isPermissionDenied` is
  true for `.unauthorized`, 401 and 403 (Errors.swift:36-44), so `load()`
  inserts the channel into `revokedChannels` and runs `withdrawHistory`
  (Session.swift:674-684), which deletes its messages, FTS rows, queued
  visits and every projection (Store.swift:707-728); `flush` marks
  401/403/`.unauthorized` sends `.rejected` (Session.swift:980), and
  CollectionWindow.swift:311-312 nulls projections the same way. Re-login
  races too: a load on the old client after `invalidate()` gets
  `.unauthorized`. Scenario: the refresh token is revoked server-side;
  every open or restored conversation says "Access changed", its cached
  history and pending read receipts are deleted, queued sends turn
  Rejected, and signing in again reloads only the latest 100 rows. Fix: a
  client built with tokens never falls back to guest (throw `.unauthorized`
  without sending; keep guest mode explicit for onboarding discovery,
  Onboarding.swift:129); in `load()`, revoke only on an authenticated 403
  and route `.unauthorized`/401 to an account-level sign-in state with no
  purge; keep sends `.retryable` on `.unauthorized` (this replaces the
  older "flush maps unauthorized to rejected" note). Acceptance: a
  RavenProtocolTests case where, after an `invalid_grant` refresh, `rpc`
  throws `.unauthorized` and the stub sees no unauthenticated request; a
  self-check where `get_messages` throws `.unauthorized` leaves
  `revokedChannels` and the cached rows intact.
- **@mentions and replies in threads never notify unless the thread was
  opened this session (opus55 A3).** `[V]` `raven_mention`'s `channel_id`
  is the thread ID for thread messages. `shouldNotify` gates on
  `rootAncestor(of:threadParents:)` (ChannelPolicy.swift:56-60), and
  `threadParents` fills only when a thread is opened, searched, sent to or
  routed from a notification, so at launch it is empty and the gate
  returns false (Session.swift:1372). `raven:unread_thread_count_updated`
  is listed (Endpoints.swift:111) but never handled; #158's gate works
  only for threads already known. Fix: resolve an unknown ID with
  `client.channelReadContext` (as `notificationThreadTarget` does,
  Session.swift:385-401), record the chain, then gate; memoize failures.
  Treat `unread_thread_count_updated` with `new_message` and a foreign
  `sent_by` as a trigger. Also notify the mention itself: `raven_mention`
  carries `message_id`, so fetch that message instead of the newest
  foreign row (opus55 A idea 5). Acceptance: an `event()` self-check with
  an unknown thread ID delivers one notification after one read-context
  lookup, and a repeat for an ID whose lookup failed sends no request.
- **In Markdown mode, focus and typed text can go into the hidden Visual
  composer (opus55 D1, F7).** `[V]` paths, `[H]` AppKit key routing to a
  hidden first responder. Sidebar Return runs `openSidebarSelection()`,
  which returns early for the open conversation and then calls
  `makeFirstResponder(self.composer)`, the Visual `ComposerView`, even when
  hidden (ConversationShell.swift:502-507). Services ▸ Compose in
  Nevermore inserts into `controller.composer` (App.swift:186-195), and its
  size check covers only the selection, not the draft plus the selection
  (compare #137). `InlineComposer.load(_:focus:)` defaults to
  `focus: false` (InlineComposer.swift:226-256), which `restoreDraft()`
  uses when opening a conversation whose draft is Markdown, in a new window
  (`initialFirstResponder = composer`, ConversationShell.swift:479) and
  after an edit is saved or cancelled (ConversationWindow.swift:1986,
  2080). In Markdown mode persist and send read only the source
  (InlineComposer.swift:209-212), so text typed into the hidden view is
  never saved or sent, and `switchMode(.visual)` later overwrites it
  (:196-197). Scenario: a conversation in Markdown, arrow to its sidebar
  row, Return, type "hello": nothing appears, Return sends the old source
  and "hello" is lost. The ink animation and take-back read the hidden
  Visual composer too (InkController.swift:165-176, 702, 737); the store
  guard keeps take-back from overwriting a Markdown draft, so the visible
  defect there is stale words flying. Fix: `focusComposer()` at
  ConversationShell.swift:506; insert through `activeComposer` with a
  combined draft-plus-selection size guard in `composeSelection`; in
  `updateSurface`, move first responder to the newly shown editor if it
  sat in the hidden one; read the active editor in `InkController`.
  Acceptance: an InlineComposerSelfChecks case calls
  `sidebar.onActivate?()` in Markdown mode and asserts
  `firstResponder === inlineComposer.textView`; a fresh-window case in
  `ComposerSizingSelfChecks.runMarkdown`.
- **An unsaved message edit is discarded by navigation or closing the
  window (opus55 D2).** `[V]` `select()` sets `editing = nil` and swaps out
  the edit's private NSTextStorage without checking for changes
  (ConversationWindow.swift:1074-1079; the storage is created at :2091).
  `selectedSidebar()` calls `select` even for the conversation already
  shown (:1045-1051), and `leaveConversation()` (:1128), `use(_:)` (:916)
  and `windowWillClose` (:1571) discard the edit the same way. Quit already
  asks about the same state (ApplicationLifecycle.swift:39-50), and
  `reveal` refuses to navigate a window with an open edit
  (App.swift:299-304). Scenario: Up arrow on an empty composer, change a
  long message, then click the same conversation's sidebar row (or ⌥⌘↓,
  ⇧⌘H, Back, ⌘W): the edit is gone with no prompt. Fix: one guard reusing
  Quit's changed-edit comparison, called from `select`,
  `leaveConversation` and `use`, plus `windowShouldClose`; skip `select`
  when the clicked row is already showing. Acceptance: a self-check with an
  injectable confirmation seam (like `makeFileInspectorSavePanel`): edit,
  change, `select(other)`; the prompt is requested, and "Keep Editing"
  leaves `editing` and the channel unchanged.
- **Format ▸ Mention Person… can mention the wrong person (opus55 D3).**
  `[V]` ConversationActions.swift:346-357 builds a popup from `full_name`
  titles and maps the chosen index back into `users.array`, but
  `SheetPrompt.choose` fills it with `addItems(withTitles:)`
  (SheetPrompts.swift:63), which drops an item whose title repeats, so
  every entry after the first duplicate name maps to the wrong user, and
  that user is notified. The command also re-fetches
  `raven_users.get_list` on every use and has no sorting or search, and
  its Visual branch inserts a `<p>`-wrapped render that can win the
  dominant-metadata choice and turn a list item or quote into a paragraph.
  Fix: make the command insert "@" and open the existing mention popover,
  or a sheet keyed by user ID from `session.userNames`, inserting through
  `insertMention`. Acceptance: with two users of the same name, choosing
  the second inserts the second user's ID, and a mention inside a list item
  keeps the list.
- **Typing before the first draft restore finishes overwrites the saved
  draft (opus55 D4).** `[H]` (timing). On the first open of a conversation
  in an app session, `select()` installs an empty shared storage
  (ConversationWindow.swift:1075-1078), and `restoreDraft()` reads the
  store asynchronously (:1846-1853) behind a serialized `DatabaseQueue`
  that can wait on history writes, while the composer is already editable.
  `persistActiveDraft()` has no "not yet restored" guard and bumps the
  revision (:1743-1782), so the restore discards what it read (revision
  guard, :1854) and the upsert replaces the stored draft, attachments and
  `replyTo` included. Fix: keep the drafts `loadDraftMarks()` already
  reads (Session.swift:736-739) so `select()` restores synchronously, or
  defer saves while a restore is pending and merge typed text into the
  stored draft. Acceptance: hold the store read in a fixture, type, then
  release it; the stored attachments and reply survive with the typed text.
- **Saved Messages' "Actions…" button removes the selected message from
  Saved at once (opus55 E2).** `[V]` `manage()` `case .saved` posts
  `save_message add:false` with no sheet, confirmation or undo
  (CollectionWindow.swift:447). The button reads "Actions…" for every kind
  (:42); only Reminders and Scheduled show a choice. Fix: title the button
  per kind ("Remove from Saved"), confirm with the message named or offer
  Undo through `add:true`, and hide it for kinds that only open.
  Acceptance: a collection self-check that the Saved button names its
  action and that the removal can be undone or is confirmed.
- **An open poll refetches after every account-wide session change, and a
  network blip erases it (opus55 E5).** `[V]` (blip path `[H]`). Any
  `.sessionChanged` schedules a `get_poll` read 300 ms later
  (PollWindow.swift:280-301), and `Session.fail` itself posts
  `sessionChanged`. Any read failure calls `invalidate`, which clears the
  options, the voters and the unsubmitted choice (:350-355, :468-484).
  Fix: keep the last snapshot on transient errors with a status line and
  Refresh; invalidate only on permission or 404 errors; refetch only when
  the poll's message changes. Acceptance: with a transport error injected
  on refresh, the options and an unsubmitted choice stay; a 404 still
  invalidates. Appendix C 15.4 recorded the erase as a product call.
- **Restoration drops Home and Search windows, splits their tab group and
  scrambles tab order (opus55 F2).** `[V]` (exact order `[H]`).
  `persistWindows()` keeps only windows with a `currentLocation()`
  (App.swift:205), which is nil on Home and search results. If the
  tab-group leader was dropped, every remaining tab is restored as a
  standalone window at the same frame (:239-245), stacked exactly on top
  of each other. Tabs are inserted `.above` the fixed leader (:240), so
  [A,B,C] comes back as [A,C,B], and the selected tab is not saved.
  Open Inbox, Threads and Later collection windows are not restored at all
  (`App.swift` `persistWindowStates`; Appendix C 15.5; the bad-eel-mine
  pass's 1.5 entry, consolidated here). Fix: save every window with a
  live session, with the place as an enum (conversation, home, search
  criteria) plus `isSelectedTab`; insert at the end of the group, then
  reselect. Acceptance: a `WindowStateTests` round trip for a three-tab
  group whose leader shows Home restores one group in the same order and
  selection.
- **SwiftSoup parses untrusted HTML in time quadratic in nesting depth,
  before any codec limit applies (opus55 B3).** `[H]` (traced in the
  SwiftSoup 2.14.3 source, not measured). `RichTextCodec.parse` checks
  only `utf8.count <= 1 MiB` before `SwiftSoup.parseBodyFragment`
  (RichText.swift:33-34); depth 64 and 20,000 nodes are checked only on
  the finished tree (:37-38). `LinkPreviewParser.preview` parses up to
  2 MiB of a web page (LinkPreview.swift:253-257), and `Store.searchText`
  parses up to 200,000 characters inside the write transaction
  (Store.swift:922-930). SwiftSoup has none of jsoup's caps:
  `inButtonScopePFast` scans the whole stack when an unknown tag is on it
  (HtmlTreeBuilder.swift:1227-1238, 1092-1122), for every `<div>`, `<ul>`,
  `<blockquote>` and `<p>` start tag, and every text token runs
  `reconstructFormattingElements` with a full-stack `onStack` scan.
  Scenario: a page of `<title>t</title><x>` plus about 400,000 `<div>`
  (2 MiB) behind a link pasted into the composer is roughly 8e10 scope
  steps, minutes on one pool thread while the preview actor serves
  nothing; a 1 MiB message body of the same shape is parsed on the main
  actor at first render and inside the store's write transaction (whether
  Raven's server-side sanitizer lets such a body through is unchecked; the
  preview path has no server in between). Fix: a linear byte pre-scan at
  all three entry points that counts start tags (reject above 20,000, the
  node cap) and approximates nesting (start minus end tags, ignoring void
  elements; reject above 256); for previews, also cut at the first `<body`
  or `</head>`. Acceptance: in `RichBoundaryTests`,
  `"<x>" + String(repeating: "<div>", count: 40_000)` throws within 100 ms
  (measured with `ContinuousClock`); a `LinkPreviewParserTests` case with
  the 2 MiB page.
- **Staged files orphaned by a crash are never reclaimed (opus55 B status
  check).** `[V]` `stage(file:)` creates the file before inserting its row
  (Store.swift:753 vs :763) and nothing reconciles at `init`, so a process
  death between the two leaves a file that `pruneStaging` never sees and
  the budget never counts. A second case: rows staged but never referenced
  by a saved draft (a crash between `stage` and the draft save,
  ConversationFileDrops.swift:25-33). At store open, delete files under
  `staging/` whose path is absent from the table (match `path`; the file's
  UUID name is not the row id) and drop rows that no draft or non-terminal
  send references. Acceptance: write an orphan file and an unreferenced
  row, reopen, and assert both are gone and the budget is free.
- **Offer to re-attach orphaned account directories (opus55 F1
  remainder).** Before #232, an unreadable `accounts.json` was overwritten
  by the next sign-in, orphaning every older `<UUID>` account directory and
  Keychain item, durable outbox included; #232 sets the file aside. For
  stores orphaned before it, re-attach `<UUID>` directories by origin and
  user. #232 does not do this; it only sets the unreadable file aside.
- **`pruneStaging` protects files named in unreadable terminal rows
  (opus55 B2 follow-up, after #229).** `[H]` (review finding on #229's
  diff). With #229, `AccountStore.pruneStaging` protects any staged file
  named in an unreadable operation payload, including rows whose `state`
  column is terminal (acknowledged or cancelled), so such a row can block
  an explicit discard of that file forever. Fetch `state` with the payload
  and protect only for non-terminal unreadable rows and unreadable drafts.
  Acceptance: a test makes an acknowledged operation's payload
  undecodable, then `pruneStaging(discarding: [id])` removes the file; the
  existing unreadable-pending test still protects. Applies once #229
  merges.
- **A right-click in blank transcript space drops the selection, and the
  selection-end boundary is inclusive (opus55 C3 follow-up, after #241).**
  `[V]` (code reading), small. After #241, `TranscriptView.menu(for:)`
  (ConversationWindow.swift) uses `characterIndexForInsertion(at:)`, which
  returns the nearest insertion point even in blank space, and tests
  `index >= range.location && index <= NSMaxRange(range)` against
  `selectedRanges`. So (a) right-clicking blank space (beside a short line,
  below the last message) with text selected collapses the selection and
  retargets the menu to the nearest message, where before #241 the
  selection was kept; (b) the inclusive upper bound treats the insertion
  point right after the selection as inside it, so at a boundary a link's
  commands can be omitted. Fix: hit-test the character under the pointer
  with the same glyph bounding-rect test `link(at:)` uses. Over text
  outside every selected range, move the caret there; over selected text,
  keep the selection (half-open `NSLocationInRange` on the character
  index); over blank space, keep a non-empty selection, and with no
  selection keep the old caret placement. The reviewer's
  `index < NSMaxRange(range)` change alone was declined: with an insertion
  index, a right-click on the right half of the last selected glyph would
  then collapse the selection. Acceptance: MessageCopySelfChecks cases for
  a right-click in blank space with a selection (selection kept, Copy
  offered) and for a right-click on the right half of the last selected
  glyph (selection kept). Applies once #241 merges.
- **`isRevoked` and `isArchived` walk different ancestries, and both stop
  at depth eight (opus55 B status check).** `[V]` `isRevoked` follows only
  `threadParents` (ChannelPolicy.swift:6-14); `isArchived` also follows
  `raw["parent_channel_id"]` (:26), so a revoked ancestor reachable only
  through the raw edge is missed. Both walks stop at `visited.count <= 8`
  (:8, :23; unchanged on `main`): #80's uncapped, indexed walk (7e79bcc,
  7f88396) did not survive integration, and
  ChannelPolicyTests.swift:43-48, 56-58 pin depth > 8 as fail-closed.
  Unify one ancestry walk;
  decide whether corrupt ancestry needs its own message instead of
  "archived" in `requireWritableConversation`; confirm the pinned server
  controller's walk, and that no deployment writes a self-referential
  `parent_channel_id` as a no-parent sentinel (a cycle blocks both
  checks). Section 4's "walked to their end" entry is corrected.
- **Schedule Message silently drops the reply target (opus55 D7).** `[V]`
  The validator and the guard block attachments but not `replyTo`
  (ConversationShell.swift:1403; ConversationActions.swift:123). The
  scheduled payload is text-only, and `clearScheduledDraft` then clears the
  draft, reply included. Fix: disable Schedule while a reply is set and say
  why, or ask to schedule without the reply. Acceptance: with a reply set,
  Schedule Message validates false (or asks), and the draft keeps
  `replyTo`.
- **⇧⌘U underlines Markdown text instead of marking the conversation
  unread (opus55 D8).** `[V]` The Markdown key monitor accepts `.command`
  or `[.command, .shift]` for every letter (InlineComposer.swift:80-90),
  while MainMenu.swift:187 binds ⇧⌘U to Mark as Unread. Match exact
  modifier sets. Acceptance: ⇧⌘U in the Markdown editor reaches the menu
  item.
- **Markdown Bold, Italic and Strikethrough wrap edge whitespace and refuse
  triple-click selections (opus55 D10).** `[V]` `**hello **` is not
  emphasis in CommonMark, so literal asterisks are sent
  (MarkdownSourceFormatting.swift:9-23). Trim the selection's edge
  whitespace and keep it outside the markers, as `linkingSelection` does
  (ComposerLinks.swift:85-88). Acceptance: a triple-clicked line and
  "hello " both become emphasis that round-trips.
- **Paste and Match Style skips every paste guard (opus55 D11).** `[V]`
  `pasteAsPlainText` bypasses the `paste` override
  (ConversationWindow.swift:218-238): no 1 MB bound (#137), no
  `moveCaretOutOfMarker`, no `pasteAsLink` and no link detection (the
  older entry, ComposerClipboard.swift:48). Dragged text takes the same
  route. Move the guards into `readSelection(from:type:)`. Acceptance:
  Paste and Match Style and a text drop above 1 MB are refused, and a
  pasted URL links.
- **Notifications use a different "incoming" rule from unread counting
  (opus55 B4).** `[H]` `NotificationPolicy.newestForeign` keeps
  `owner != user` (NotificationPolicy.swift:67-69), while
  `TranscriptReadPosition.isIncoming` (TranscriptReadPosition.swift:77-81,
  pinned by `serverUnreadRulesExcludeSystemAndIncludeOwnBotMessages`)
  counts the reader's own bot messages as incoming and excludes System
  rows. So an AI agent replying in a DM as the asking user is unread but
  never notifies, while "Alice added Bob" System rows notify (important
  where bots post as the asking user). Fix: share `isIncoming` and use it
  in `nextNotification`; extend the realtime sender gate
  (Session.swift:583-586) with the payload's bot flag if the pinned
  `message_created` payload carries one (check first). Acceptance:
  `NotificationPolicy` tests for an own-bot row (notifies) and a System row
  (does not).
- **Local search snippets can end in U+FFFD (opus55 B5).** `[V]`
  `SearchSnippet.local` cuts at `start + 400` UTF-16 units
  (SearchResults.swift:210-211) without aligning the end to a character,
  so an emoji straddling the cut leaves a lone surrogate. End the cut at
  `rangeOfComposedCharacterSequence(at: end).location`. Acceptance: a
  `SearchResultsTests` case with an emoji across the cut.
- **Received link previews load remote images that PRIVACY.md says are
  not loaded (opus55 B6).** `[V]` PRIVACY.md:18 says remote images other
  than GIF-service GIFs are not loaded, but `SentLinkPreviews.loadImage`
  (SentLinkPreviews.swift:152-166) fetches every received preview's
  `og:image` from arbitrary public hosts, and an older pass found the
  received previews are requested regardless of
  `ComposerPreferences.showsLinkPreviews`, which gates only the composer
  card. Gate the fetch (at least behind the link-preview setting) or
  correct PRIVACY.md; owner decision, section 3 question 12.
- **A 401 after a completed refresh forces a second grant (opus55 A7).**
  `[V]` `perform` calls `accessToken(forceRefresh: true)` unconditionally
  (RavenClient.swift:336-339); the streamed download path already guards
  with `tokens?.accessToken == token` (:228). Concurrent stale requests
  (Home's six reads, Search's fan-out) mint extra grants, and each new
  token makes `ensureRealtime` tear the socket down. Apply the download
  path's guard. Acceptance: two concurrent requests that both get a 401
  cause one grant.
- **A Raven User event blanks every name and lifts the Invisible and Do Not
  Disturb gates until the refresh returns (opus55 A8).** `[V]`
  Session.swift:572 clears `userNames`, `directory` and `userPreferences`,
  then re-renders with raw user IDs (and every profile photo downloads
  again). While `userPreferences` is nil, `recordInteraction` sends an
  active-presence update for an Invisible user (:417), and a failed
  preferences read stops Do Not Disturb from muting notifications (:1333).
  `list_update` carries `name`: invalidate only that user, and keep the
  old values until the re-read lands. Acceptance: after a `list_update`
  for one user, other names and photos stay, and no presence update is
  sent for an Invisible reader.
- **Rotate the socket's bearer token in place (opus55 A idea 2).**
  `ensureRealtime` tears the socket down when the Keychain token changes,
  about hourly, which loses events in the gap and costs a full pass. Add
  `RavenRealtime.updateAccessToken(_:)` that updates `manager.config`
  `.extraHeaders` instead. Pairs with 2.5.2's wake reconnect.
- **Search's context menu acts on the clicked row by index (opus55
  E6).** `[V]` code, `[H]` timing. Open in Conversation, Quick Look and
  Save As… capture the Int `row` (SearchView.swift:914-917); when the
  server answer reorders hits while the menu is open, the action hits
  another file. Capture the hit's `Item.key` and look its row up at click
  time.
- **Search filters apply where the UI does not show them (opus55 E7,
  E8).** `[V]` `SearchCriteria.on(_:)` keeps `attribute` and `date` for
  every tab (SearchResults.swift:424-432). `filters()` sends
  `has_reactions`/`is_thread` for Files (SearchCriteria.swift:178-182) and
  `LinkSearch.source` sends `has_reactions` (LinkSearch.swift:29), but the
  Has chip exists only on Messages (SearchView.swift:451-457, 509-513), so
  Files and Links silently apply a hidden filter; Date is hidden and
  ignored on Links but still counts as active. The local Conversations and
  People tabs keep author, date and attribute filters too (the 2026-11-23
  entry): the "clean slate" comment is wrong (SearchView.swift:410-415),
  and the self-check's `!hasFilters` asserts are vacuous because no filter
  is set (SearchSelfChecks.swift:220, 231). The In: chip on Conversations
  and People does nothing, because `reload()` ignores the scope
  (SearchView.swift:680-681, 701-703). Fix: a per-tab filter policy in
  Core (`on(.links)`/`on(.files)` drop what they cannot show), or show the
  chip; hide or honor In: on the local tabs. Acceptance: unit tests in
  `SearchResultsTests`, and a self-check that sets a real filter before it
  asserts.
- **Opening a Scheduled Messages row anchors on the scheduled document
  (opus55 E smaller items).** `[V]` CollectionWindow.swift:407-408 passes
  the scheduled document's `name` as a message anchor. Raven falls back to
  the latest page, but `requestedAnchor` stays set, so the window never
  follows new messages. Open the conversation without an anchor.
- **Outbox rows for thread replies show the raw thread ID, and
  double-click does nothing (opus55 E smaller items).** `[V]` Only
  `session.channels` is consulted (OutboxWindow.swift:184-186, 244-251).
  Resolve threads through `threadParents` and open them through the thread
  route.
- **Copying text that contains an inline GIF puts U+FFFC on the clipboard
  (opus55 C8).** `[V]` `InlineImagePresentation.embed`
  (AnimatedImages.swift:335-353) sets neither `.nevermorePictureName` nor
  `.nevermoreCopyText`. Set `.nevermorePictureName` to the alt text.
- **The thread inspector shows deleted replies as header-only rows (opus55
  C4, residual after #233).** `[V]` #233 (merged) moved reply parsing to
  `session.messageDocument(for:)`, which returns `.failed` for a deleted
  row, but the render loop still appends the author and time line and the
  file line for every cached row (ThreadInspector.swift:224-233 on `main`)
  without the main render's `deletedIDs` filter
  (ConversationWindow.swift:1234-1236 on `main`); `cachedMessages` does not
  filter deletions. The stale row lasts until the store deletion lands, or
  for good if it fails (see `message_deleted` durability above). Filter
  `session.deletedIDs` before rendering.
- **Smaller live defects re-confirmed by the opus55 status check.** Each
  was an older entry that the first consolidation of this file dropped;
  fuller text is in `git show 94b60cb:ANALYSIS.md` (old §3.5).
  - A failed Home refresh still overwrites the last good module data:
    `HomeFeed.refresh` assigns reminders, saved, threads and files even
    when the read failed (HomeFeed.swift:120-127); #216 fixed only the
    unread-thread map. Keep the last loaded value and show a per-module
    failure beside it (#71's pattern).
  - One failing `track_visit` still calls `fail()` (Session.swift:1016),
    per-operation send failures still call `fail()` (:985), and permanent
    refusals are never dropped; #186 only isolated each visit. Only
    session-level errors should call `fail()`.
  - `stop()` and `forgetAnimatedImages()` leave `animatedRequests` and
    `thumbnailRequests` populated (Session.swift:1197, :1322), blocking
    retries for up to the 300 s timeout. Clear both.
  - A rejected room join is remembered as joined: `setChannels` records
    the room when `doc_subscribe` is emitted, with no acknowledgement
    (RavenRealtime.swift:149-153); only the 60 s tick mitigates it, and
    only while a conversation is open. Confirm with a Socket.IO ack or
    re-emit the desired set on the tick.
  - A rejected reaction toggle leaves the chip's emoji veiled
    (Stickers.swift:463, 487-490, 601-604).
  - `PressTracking.next()` drops every key except Escape during a sticker
    drag (Stickers.swift:902-909).
  - A Quick Look window can outlive its message's deletion: the
    `attachmentActivity` calls at ConversationWindow.swift:2395 and :2404
    pass no `messageID`.
  - `AttachmentWindow.saveCopy`'s pre-guard defeats the documented
    save-panel fallback (AttachmentWindow.swift:130 vs
    AttachmentExport.swift:13-17).
  - Composer: Markdown list and quote commands put one marker before a
    multi-line selection (MarkdownSourceFormatting.swift:36-38); Escape in
    a table cell discards the whole table edit (TableEditorSheet.swift:74)
    and the sheet is not resizable; Insert Link does not prefill an
    existing link's URL (both paths) and in Markdown mode inserts a
    placeholder URL (MarkdownSourceFormatting.swift:40, 46).
  - Composer: one send landing removes Undo Send for every other pending
    send (`removeAllActions`, InkController.swift:303, 505), and
    `sendWasAccepted` clears the whole undo stack on every send
    (ConversationWindow.swift:2003).
  - Composer: take-back loses Markdown mode, because `SendOperation` does
    not keep the accepted draft's editor state (Store.swift:457); persist
    it on acceptance.
  - Composer: formatting, link and mention commands inside a code block
    emit markup the codec reads as read-only, so the draft is unsendable
    until undone; add one shared code-context guard (the mention popover
    path is already guarded).
  - Composer: U+2029 splits paragraphs for NSString but not for the app
    layer's structure rules (ComposerStructure.swift:100;
    RichTextAdapter.swift:559); Core handles it.
  - Composer: trait toggles can replace IME marked text, because they lack
    `hasMarkedText()` guards (Escape was fixed by #106).
  - Composer: Clear Formatting is enabled in Markdown mode, does nothing
    there and renames the previous undo step (adds to Appendix C 15.2).

## 1.3 Performance and stutter

- **Every session change rebuilds every open transcript.** `render()` reads
  up to 5,000 rows and decodes them, re-reads outbox operations, rebuilds the
  attributed string for up to 500 messages and calls `ensureLayout` on the
  whole container. Measured cached switch is 60 ms p50 / 106 ms p95 against a
  100 ms target. Fixes, safest first: notify only when something changed; a
  render fingerprint; apply `message_created`/`message_edited` payloads
  directly; append tail messages instead of rebuilding. Count `render()` per
  incoming message. (`ConversationWindow.swift` render path.) The opus55
  pass found all four fixes still open on `94b60cb`: refresh, load and
  flush notify unconditionally, and the observer at
  ConversationWindow.swift:831-834 renders on every notification. A
  reconciliation pass posts `notify()` 3+N times, so first coalesce posts
  to one per main-runloop turn (opus55 A idea 4). 1.1 item 2 (A2, below)
  removes most of the passes that start this.
- **A render reads 5,000 rows for a 500-row window.** `render()` only needs
  the tail plus the `historyUpperID` cursor; bound the store query to the
  window it will project. `MessageWindow.bounded` already projects in
  memory.
- **Composer saves, parses and snapshots on every keystroke (opus55 D5,
  D6).** `[V]`
  - Save: each keystroke encodes the draft to HTML and writes SQLite.
    Debounce about 300 ms, flushed on send, switch and close.
  - Parse: after every save, `holdsContent` → `hasText` →
    `validatedHTML()` parses the whole draft twice with SwiftSoup on the
    main actor just to decide the sidebar pencil (Session.swift:743-745,
    764; DraftEditorState.swift:29-36). In Markdown mode, `currentDraft`,
    `updateLinkPreview` (a full attributed render just to list links,
    ConversationShell.swift:826-829) and the writer's own `restoreDraft`
    parse again: about 4 cmark parses, 5 SwiftSoup parses and 1 render per
    key, growing with length (unmeasured). Auto-link correction also
    enumerates the whole draft per keystroke. Keep one memoized document
    per revision, pass `holdsContent` into `save`, and read links from the
    document.
  - Undo: Markdown Undo removes one keystroke at a time. The engine's undo
    is disabled (InlineComposer.swift:125), and every change registers a
    whole-state snapshot (the source plus a copy of the Visual attributed
    string, :141-159, :214-218) on an event-grouped UndoManager with no
    coalescing and no `levelsOfUndo` cap, which costs memory on long
    drafts. Coalesce contiguous typing snapshots; break the run on a
    selection jump, paste, formatting, mode switch or a pause of about
    1 s; cap the levels.
  - Acceptance: count parses and SQLite writes while typing 20 characters
    in each mode; one Undo removes a typed word, not a letter.
- **The draft's own window reloads after every keystroke.** The
  `.draftChanged` observer calls `restoreDraft()` for every window showing
  the conversation, including the writer, which reads the draft back from
  SQLite (ConversationWindow.swift:835-838 on `94b60cb`). Carry the saved
  HTML in the notification and skip the reload when `displayHTML` already
  matches.
- **Copy Transcript parses every message on the main thread.**
  `plainBody(of:)` calls `RichTextCodec.parse(message.html)` for each
  displayed message even though `render()` filled `session.messageDocument`.
  Read through the cache and fall back only on a miss.
  (`ConversationWindow.swift`, :2184-2187 on `94b60cb`.) `CodePresentation`
  (:95, :108) also still parses directly; the context menu's code-reader
  item uses the cache since #168 (opus55 status check).
- **The reading position parses every timestamp on every render.**
  `TranscriptReadPosition.observe` runs `ServerTimestampParser.date` for up
  to 5,000 rows per render; memoize `(id, creation) -> Date` per session.
  (The opus55 pass counted up to 2,500 rows per render, called at
  ConversationWindow.swift:1239 on `94b60cb`.)
- **`JSONValue.nested` re-decodes its string on every access.** The
  transcript reads `message_reactions` once per message per render and again
  per sticker hit-test. Cache the decoded value beside the message.
  (Models.swift:61 on `94b60cb`.)
- **Store writes block each other.** `cacheMessages` parses HTML for FTS
  inside the write transaction (since #181 only for changed rows, still
  inside `queue.write`); `stage(file:)` copies up to 64 MB inside a write
  and fsyncs; `trimMessages` is skipped for unchanged pages but runs on any
  new row and unconditionally in `acknowledge`, with two DELETEs per cached
  channel and an unindexed global sort (Store.swift:934-960 on `94b60cb`).
  Copy staged files to a temporary location and rename inside a short write
  after re-checking the budget. Trim only the channels a write touched, and
  run the global pass only above 20,000 rows: that turns "channels × full
  FTS scan + full sort" per incoming message into one channel's work
  (opus55 B idea 1).
- **`messages_fts.id` is `notIndexed()`, so every delete scans the index.**
  Use an external-content FTS table keyed by `messages.rowid`, or an
  `id -> rowid` side table, and delete by rowid. (Store.swift:255-258;
  deletes at :633, :719, :914, :939, :953 on `94b60cb`.)
- **The 8 MB default RPC budget silently truncates large reads.**
  `get_list` is read with `try?`, so a larger site keeps an empty directory
  and DM titles fall back to raw user IDs. Give the directory and history
  reads their own budget and surface the failure. (RavenClient.swift:326;
  `try?` at :482 on `94b60cb`.)
- **Response and download bodies are read one byte per await.**
  `RavenClient.readBounded` and `download(_:to:)` iterate
  `for try await byte in bytes`, appending one `UInt8` per iteration; a 20 MB
  attachment is 20 million async iterations. `URLSession` does not expose
  chunked async bytes, so a legacy delegate or a chunking adapter is the
  likely fix. Measure before changing.
- **Memory grows with every channel ever opened.** With retain-history off,
  `memoryMessages` keeps up to 1,500 messages per channel; shared text
  storages and undo managers are never evicted; `deletedIDs` and failure
  maps grow without bound. Bound them. (Re-confirmed by the opus55 pass;
  pruning runs only with retention on, Session.swift:553 on `94b60cb`, and
  2.5.2 records the same gap. Prune to active interests either way.)
- **Bound media metadata as well as decoded frames.** The GIF URL registry
  (`animatedSources`) and failure map have no per-channel or time bound.
  Measure first, then tie them to warm windows or expiry.
- **Let fast Home modules appear independently.** `HomeFeed.refresh` awaits
  all six modules before publishing any, so an immediate reminder waits for
  the slowest (a 5,000-row sent list). Publish per module and count Home
  rebuilds. (Re-confirmed live; #116 fixed the early `loadedAt` stamp.)
- **Measure File inspector latency during selection.** Time the ImageIO
  metadata read, workspace icon lookup and Quick Look setup separately; move
  any stage that blocks input.
- **Loading older history evicts the live edge.** `Session.load` keeps
  `prefix(1500)` when paging deeper than 1,500 messages, so the newest rows
  leave `memoryMessages` and the rendered transcript until the next socket
  load. Keep the reader's span plus the newest page. (`Session.swift`.)
  The opus55 pass found this happens only with history retention off.
  Section 4 keeps the older window on purpose (rendering slices around
  `historyUpperID`), so keep that window and add the newest page rather
  than switching to `suffix(1500)`.
- **Site-wide messages and failed reconnect attempts each trigger a full
  reconciliation and re-renders (opus55 A2).** `[V]` Every non-presence
  event calls `notify()` and `requestReconciliation()`
  (Session.swift:587-588). The org-wide `doctype:Raven User` room delivers
  one `raven:unread_channel_count_updated` per message in every regular
  channel on the site, including private ones the reader cannot see
  (section 5 has the server side); `thread_reply` and
  `channel_members_updated` use the same room. Socket.IO retries every
  1.5^n s, capped at 5 s (RavenRealtime.swift:75-77), and each failed
  attempt reaches `event("error")`, which runs a Keychain read
  (`ensureRealtime`, Session.swift:557, :576), `notify()` and a pass. One
  pass costs four or more RPCs plus a `get_messages` and a 5,000-row store
  read per open conversation (:651). On a busy site that is 4-6 RPCs per
  second per client and 3+N renders per window per message posted anywhere
  (37-106 ms each); offline, or with the site's socketio service down, the
  same every 5 s or less, with the status flapping between "realtime
  unavailable" and "HTTP only". Fix: classify events first; drop org-room
  events for channels that are not member rows; for member channels run a
  debounced counts-only read and refresh the sidebar; reconcile only on
  `connect` and joined-room message events; on `error`/`disconnect`
  update state and notify only when `realtimeLive` changes, leaving
  polling to `reconciliationTick`. Acceptance: a ReconciliationSelfChecks
  case with a counting `readRPC`: 20 org-room events for a non-member
  channel give 0 RPCs and 0 posts; 20 `error` events give at most one post
  and no extra pass. #223 (open) covers only the notification half (A1).
- **An offline mode driven by `NWPathMonitor` (opus55 A idea 3).** When the
  path is unsatisfied, disconnect, show "Offline" and skip passes and
  flushes; when it is satisfied, connect, run one pass and flush at once.
  This also ends A2's reconnect loop while offline.
- **Typing in any composer rebuilds Home in every other window of the
  account (opus55 E4).** `[V]` Each keystroke saves the draft, which posts
  `.draftChanged` (Session.swift:719). HomeView answers with
  `refreshLocal()` and a full `setNeedsReload()` (HomeView.swift:103-112 on
  `main`), at most every 80 ms. A rebuild creates seven new glass cards,
  ranks up to 5,000 sent rows, parses titles with SwiftSoup and replaces
  every `HomePressable`, dropping a Full Keyboard Access focus ring or the
  VoiceOver cursor. #214 (merged) fixed the stale Later snapshot by calling
  `refreshLocal()`, which now also reads drafts and the outbox per
  keystroke. Fix: observe `.sessionDraftMarksChanged` (fires only when
  `draftChannelIDs` changes, Session.swift:709-710) and drive Later from
  `session.draftChannelIDs`; if Later shows draft text, refresh that on a
  debounce. Acceptance: count Home rebuilds while typing 20 characters in
  another window; target none after the first.
- **Search repeats work on every publication (opus55 E12).** `[V]`
  `SearchCells.when`/`whenSpoken` build a `DateFormatter` per call, two per
  row (SearchView.swift:1235-1257); every `reload()` runs `reloadSide()`
  (:689), which re-reads `SavedSearchStore` (:957) and restarts an
  unfinished preview (:943-955); `set(_:)` scrolls the side column to the
  top (SearchSideColumn.swift:48), so a scrolled preview jumps back when
  links arrive. Re-confirmed from older entries: a query fans out to six
  requests and its preview decodes up to 1,500 messages per selected hit;
  cached hits parse HTML on the main actor, worse than recorded (a second
  pass when thread parents arrive, file hits once per tab);
  `SearchCriteria.matches` rebuilds date patterns and rescans channels per
  cached message; reloads repeat O(channels+users) work; file rows ask
  `NSWorkspace` for an icon per row and reload. Fix: cached formatters;
  reload the side column only when its inputs change; memoize per reload;
  prepare criteria once per `cachedHits`; route file icons through
  `TranscriptStyle.fileIcon(for:)`'s cache.
- **Collection windows re-filter and re-parse on every session change.**
  `restrictRevoked()` runs on every `sessionChanged` for every collection
  window (ConversationWindow.swift:833 on `94b60cb`) and re-filters and
  re-parses the visible rows' HTML even when nothing was removed; the
  collection filter also parses every record's HTML per keystroke. Return
  early when nothing was removed and cache the plain text per record
  (opus55 E1). #231 adds the early return (no re-filter or reload when
  nothing was removed); the per-keystroke parse and the per-record cache
  remain.
- **The theme editor's contrast audit grows exponentially and runs on the
  main thread at every edit step (opus55 F3).** `[V]` growth, timing
  estimated. `ThemeAudit.decoratedSamples` (ThemeRules.swift:96-117)
  multiplies the sample stack by (1 + colors) per ornament sharing an
  anchor (a `.fill` ornament joins every group, :123-130), then adds a
  copy per motif color; `violations` (:34-60) checks text, code, secondary
  roles and every name color against all of them. The editor runs it from
  `syncStatus()` on every `reload()` (ThemeEditor.swift:110, 123-131),
  which runs on every `applyThemeEverywhere`, that is every step of a
  color-well or slider drag, and the stepper's "+" appends a copy of the
  last color (:417-418), so duplicates multiply too. Synthwave plus four
  Bottom ornaments with six colors gives 43,218 stacked samples, about
  260k decorated samples and about 3M contrast checks per drag step; at
  the editor's limits about 60M samples per array. The same drags re-apply
  chrome to every window per step (ThemeIntegration.swift:19; the backdrop
  slider takes the same path; Appendix C 15.5), and the audit groups
  scanlines and aurora by an anchor their drawing ignores (1.5, theme
  editor). Fix: deduplicate composites after each ornament (`ThemeColor`
  is Hashable), stop each role at its first violation, coalesce drag steps
  and move the audit off the main actor; keep the exact audit for presets.
  Acceptance (NevermoreCoreTests): "+"-duplicated colors give the same
  sample count as one color; the worst case finishes in under about 50 ms;
  preset verdicts are unchanged.
- **Theme ornaments redraw on every live-resize frame.** Each redraw opens
  one full-pane transparency layer per ornament (ThemeArt.swift:152-160;
  ThemeBackdropView.swift:126). Skip redraws while `inLiveResize` and draw
  once at the end. (Appendix C 15.5, detail from the opus55 pass.)
- **Prefetch media around the reading band (opus55 C idea 2).** Prefetch
  thumbnails and link-preview pictures for about 0.75 screens around the
  band (read receipts keep the strict band). Land the thumbnail LRU (below)
  first.
- **Decode `JSONValue` string-first (opus55 B idea 2).** Try decodeNil,
  String, Double, Bool, array, then object (Models.swift:5-13). Each failed
  `try?` builds a DecodingError, so this removes about two throws per
  string field on every store read.
- **Trim trailing brackets in linear time in `LinkDetection` (opus55 B
  idea 5).** Today each trailing `)` recounts the whole token
  (LinkDetection.swift:89-99, 139-148), O(n²) on paste and on every
  keystroke near an automatic link.
- **Smaller render, scroll and store costs re-confirmed by the opus55
  status check.** Older entries the first consolidation dropped; fuller
  text in `git show 94b60cb:ANALYSIS.md` (old §4.2-§4.6). Line numbers are
  on `94b60cb`. See also the list at the end of 2.5.3.
  - Raven gaze re-evaluates every visible sidebar row per mouse move
    (Unkindness.swift:332-343); throttle or coalesce.
  - The sidebar's unread count is a linear scan per row, done twice
    (ConversationShell.swift:940-943); build a dictionary once per refresh.
  - The GIF overlay re-places every view per scroll frame and forces full
    layout when layout is incomplete; its cache `touch` is O(n) per lookup
    (AnimatedImages.swift:72-75, 225-271).
  - The first render parses up to 500 messages with SwiftSoup on the main
    actor; prewarm the document cache off the main actor after
    `cachedMessages`.
  - `TranscriptAccessibility.refresh()` plain-texts every message on every
    render even with VoiceOver off (called at
    ConversationWindow.swift:1468); build entries on first rotor or action
    access.
  - The thread inspector (cheaper since #233) and the Outbox window redo
    their work on every `sessionChanged`; observe the conversation or the
    outbox specifically.
  - A deletion or revocation still clears the whole document cache when it
    is recorded (Session.swift:93-94; #110 removed only the per-lookup
    clear); scope eviction to the withdrawn IDs.
  - The day pill runs two `enumerateAttribute` passes per scroll frame;
    cache its paragraph range.
  - Link-preview and image arrivals re-render every open window
    (SentLinkPreviews.swift:123, :169); scope the invalidation to windows
    showing the conversation.
  - `load()` still reads 5,000 cached rows per load for the deletion diff;
    #181 removed only the unchanged-row upserts.
  - `upload` reads the whole file and then copies it into the multipart
    body, about 2x peak memory; use `httpBodyStream` or a chunked append.
  - `AnimatedImageCache` clears all source sizes at 4,096 keys, so in-view
    GIFs can change aspect ratio; evict per key.
  - Decoded thumbnails are a 20-entry FIFO shared by every channel, so an
    image-heavy conversation evicts rows still on screen and re-downloads
    them; use a bounded LRU keyed by recent use (measure memory first).
- **The Outbox reload and account removal decode every pending payload
  twice (opus55 B2 follow-up, after #229).** `[V]` (code reading), small.
  After #229, both call `AccountStore.operations()` and then
  `unreadableOperationCount()`, which reads and decodes the same rows
  again only to count failures. Add one store call that reads pending
  rows once and returns the readable operations with the unreadable
  count, so the list and the count also come from one snapshot.
  Acceptance: a StoreTests case with readable and unreadable rows checks
  both results from the single call; both callers use it. Applies once
  #229 merges.

## 1.4 Visual and layout

- **The toolbar title is drawn over transcript text (opus55 V1).**
  Implemented in #234 (open, not merged): an explicit blur edge under the
  toolbar (`TranscriptTopEdge`). Section 5 records why the native scroll
  edge cannot engage in the transcript.
- **The sidebar selection ignores the theme accent.** Under a palette theme
  the sidebar selection is a system-blue pill (`.sourceList`,
  ConversationShell.swift:499 on `94b60cb`). Add a themed row view for
  non-Classic themes; `SearchRowView` shows the pattern.
- **No design scale.** About 15 spacing values, 8 corner radii and 13 font
  sizes including 9.5, 11.5 and 12.5. Adopt one spacing scale and radius
  ladder. See 1.7.
- **Surfaces that ignore the theme.** Thread inspector, code blocks, the
  day-divider pill, resting reaction chips and the "customized" badge on
  dark posters (ThemeSettingsView.swift:223). See 1.7 sweep 2. Sent link
  preview titles are themed since #191. Code blocks are still drawn as
  underlined links ("Open Reader · Copy Code") above a grey monospace run;
  since ThemeIntegration.swift:146-147 they use the theme link color but
  remain text links. Draw the header as a caption row in secondary text
  with `doc.on.doc` and `arrow.up.left.and.arrow.down.right` buttons
  (opus55 V14).
- **The empty composer is three lines tall and always shows the formatting
  bar and Visual/Markdown control.** About 150 pt of chrome per window. Show
  the bar on focus or when the draft has text, or let the user hide it.
  ComposerSizingSelfChecks.swift:20-21 pins the current size as intended,
  so ask the owner first (section 3, question 10).
- **Short conversations hang from the top.** Three messages leave about
  300 pt of empty pane above the composer (seen again in #design, opus55
  V3). Pad the top by the unused height; this needs `textContainerOrigin`
  instead of `textContainerInset.height` in every geometry helper, so do it
  as its own change with screenshots.
- **Search rows have fixed heights (62/66 pt) that can clip a two-line
  snippet.** Compute the height from the snippet.
- **The theme editor clips at its right edge.** The window is fixed at
  640 x 400 pt and is not resizable (ThemeEditor.swift:50-51, :58). The
  Wallpaper tab's ornament row is about 761 pt wide; on the Colors tab of
  "Customize Vaporwave" the tab box loses its right border and the "Reset
  to Preset…" button is cut off (screen evidence, opus55 V2). Make the
  window resizable or size it to its content; wrap the wells or enable a
  horizontal scroller.
- **Onboarding and Account Preferences ignore the theme.** System colors and
  fonts only; no raven mark on the first-run window.
- **Empty states are bare.** Collections show "No Items"/"No Matches";
  Saved Messages' empty state is one grey sentence in an empty window
  (opus55 V10). Reuse the Search empty-state component (icon, title,
  detail, action).
- **A day divider and the unread divider stack at one boundary (opus55 V4,
  idea 7.7).** `[V]` "Saturday, 7 November" then "Unread messages" take two
  rules for one boundary. When the first unread message starts a new day,
  draw one divider: "Unread · Saturday, 7 November". Acceptance: a layout
  self-check with the first unread message at a day start finds one rule.
- **Vaporwave's horizon line cuts across messages and Home cards (opus55
  V5).** `[V]` Its motif shapes and horizon sit directly under message text
  and avatars; the horizon reads as a divider between two messages, and on
  Home it runs through the People card. Lower ornament opacity inside the
  reading column, or fade the backdrop under the text column as the
  composer glass does.
- **Messages peek out below the floating composer (opus55 V11).** `[V]` In
  a scrolled conversation a 14 pt band of transcript ("Sam Taylor 16:46")
  shows between the composer glass and the window's bottom edge. Fade the
  transcript under that band, or end the scroll content at the glass.
- **The Settings window changes width between panes (opus55 V8).** `[V]`
  571, 489, 480, 488, 706, 488 and 480 px, so it jumps sideways on every
  tab switch. Keep one width (the widest common pane) and animate only the
  height; Appearance can stay wider if needed.
- **Settings ▸ General: the interface-sound volume slider is not indented
  under its checkbox and stays enabled when sounds are off (opus55 V9).**
  `[V]` Indent it and enable it only while the checkbox is on.
- **At 700 pt the sidebar keeps 300 pt, 43% of the window (opus55 V12).**
  `[V]` Search moves into the toolbar overflow (») first. Let the sidebar
  give width back before toolbar items overflow; related to NM-07 (1.10).
- **The hover bar draws beneath GIF, YouTube and ink views (opus55 C9).**
  `[V]` The bar is added once (ConversationShell.swift:1134); later
  `addSubview`s of `AnimatedImageView`, the YouTube embed and ink blots sit
  above it, and a WKWebView in the overlap takes its clicks. Call
  `addSubview(hoverBar, positioned: .above, relativeTo: nil)` on every
  placement.
- **The People strip forces Home's column wider than a narrow pane (opus55
  E11).** `[H]` Five 84 pt people need about 464 pt
  (HomeView.swift:435-455, 1071), and the column width constraint is only
  priority 751 (:80-85). Let the strip show fewer people or scroll below
  that width.
- **New windows open exactly on top of the frontmost window (opus55 F6).**
  `[H]` Every new window takes the one remembered frame
  (ConversationWindow.swift:828), and nothing cascades. Cascade from the
  frontmost window when another visible window holds that origin.
- **The update notice text uses the theme accent (opus55 F11).** `[V]` The
  contrast audit checks the accent only for shapes (3:1). Use
  `.themeAccentText` (AppUpdateController.swift:146; HomeView.swift:825 has
  the same pattern).
- **Smaller visual details re-confirmed by the opus55 status check.** The
  composer toolbar's inline-code button lacks the grey chip background the
  renderer draws (the orphan background after Clear Formatting is fixed by
  #213, merged `0354f12`); Home's Files empty state stacks two notes;
  Search file rows
  install two required sizes for one icon (`HomeFileIcon` activates
  28 x 28 and the hit cell 16 x 16 on the same anchors), so Auto Layout
  breaks one and logs a conflict per row: give the icon a size parameter
  and pass 16 from Search.

## 1.5 UX and accessibility

- **The window subtitle carries little information.** Channels show their
  workspace; DMs show nothing. Show the channel description or member count,
  and for DMs presence, custom status and the person's local time. Reuse the
  Channel Details fields. (`ConversationShell.swift` updateWindowTitle.)
- **Routine failures are app-modal alerts.** `showError` runs
  `NSAlert.runModal()` for send, download, reaction, poll, search and
  collection failures. DECISIONS keeps them app-modal; see section 3,
  question 3 before changing. Remove Account's confirmation also uses
  `runModal()`, while Settings' other confirmations are sheets.
- **Reaction chips cannot be toggled from the keyboard or VoiceOver.** Add
  Toggle Reaction and Remove My Reaction actions per message.
- **New messages arriving while scrolled away are not announced.** Post a
  throttled announcement.
- **Jump to Latest is not in the key-view loop.** Test pane focus
  restoration first (section 3, question 4 and NM-06).
- **The inline GIF placeholder has no accessibility description.** Stills
  now say "Image, alt"; the placeholder still says nothing.
- **Account Preferences and SheetPrompt accessory controls have no
  accessibility labels.**
- **Reduce Transparency is honored nowhere.** Use
  `accessibilityDisplayShouldReduceTransparency` to make the composer and
  panels opaque.
- **Convenience list.** Favorites shortcuts; Undo for mute/favorite/archive;
  the hover bar disappears on any scroll (ConversationShell.swift:1163 on
  `94b60cb`); the composer text size does not follow the reading size;
  saved searches cannot be renamed; the emoji picker shows `:name:` without
  the image; the selected outbox error is only a tooltip; Cancel Send
  discards text instead of taking it back (its confirmation now suggests
  copying the text first, OutboxWindow.swift:288); GIF settings cannot
  test a pasted key; closing Account Preferences discards unsaved server
  edits; Home's Later never surfaces scheduled messages. Also re-confirmed
  by the opus55 pass from older lists: poll options toggle only on the
  small control, not the text; no opt-in sidebar sort by recent activity;
  no Mark Section Read on a workspace header.
- **Formatting commands act only on the first of multiple selections.**
  `toggleBoldface`/`toggleItalics`/`toggleUnderline` use `selectedRange()`;
  a discontiguous selection formats only its first range. Apply the trait to
  every `selectedRanges` entry. (`ConversationWindow.swift`.)
- **Change Time and Edit Reminder always open at one hour from now.** Read
  the row's `scheduled_time` or `remind_at` in the site time zone and
  prefill from it. The reminder pickers also show the scheduled message's
  "five-minute slots" text (opus55 status check).
- **Keyboard access to the File panel.** Show Message calls `scrollTo` and
  selects text without moving first responder. Route focus only on explicit
  actions and restore it on close.
- **Account Preferences can overwrite edits typed during Save.** The
  response and the recovery readback repopulate the editable server fields.
  Disable the submitted fields until reconciliation, or preserve post-Save
  edits independently. (`AccountPreferencesController.swift`.)
- **Return in the Outbox re-posts a "Review required" send without
  confirmation (opus55 E10).** `[V]` code, `[H]` key routing. Retry is the
  default button (`retryButton.keyEquivalent = "\r"`, OutboxWindow.swift:99)
  and Return activates only Retry, not the table action as first feared.
  The retryable states include `.needsReview` (:27), Retry has no
  confirmation (:269-282), GIF sends are non-idempotent `send_message`,
  and "may already have been delivered" is only a tooltip (:212). Drop the
  Return equivalent on Retry, or confirm Retry for `.needsReview` and show
  the stored error text.
- **Keyboard and VoiceOver readers never load earlier history
  automatically (opus55 C7).** `[V]` `loadEarlierIfAtTop` is wired only to
  `didLiveScrollNotification` (ConversationWindow.swift:860-862): Page Up,
  Home and the find bar do not trigger it, Previous Message stops at the
  first loaded row, and Load Earlier has no shortcut. Call it from
  `viewportKeeper.onMove`, and from `move(forward:false)` at the first
  entry (after the selection fix in 2.5.3). Related: Next/Previous Message
  clears `isFollowing` without refreshing the Jump to Latest button
  (TranscriptAccessibility.swift:198).
- **"Native formatting fallback · edit in Raven" appears under other
  people's messages (opus55 C10).** `[V]` ConversationWindow.swift:1351
  has no owner check, and any warning (a heading, an inline image, bot
  markup) sets `canEdit` false. Show the line only on the reader's own
  messages; otherwise use a tooltip.
- **Tab cannot reach the Markdown editor, and Tab inside it inserts a tab
  (opus55 D9).** `[V]` wiring. The key loop names only the Visual composer
  (ConversationShell.swift:474-479). In raw mode the engine leaves Tab to
  NSTextView, and a leading tab turns the line into an indented code block
  when sent. Rewire `nextKeyView` in `updateSurface`; handle Tab and
  Shift-Tab in the monitor, with Option-Tab inserting a literal tab.
- **The mention list closes and reopens on Shift, keeps its first anchor,
  and reopens after Escape on the next letter (opus55 D12).** `[V]` Any
  modifier, Shift included, closes it (MentionPopover.swift:91), so every
  capital letter re-shows it and resets the highlighted row; it anchors
  only when first shown (:79-87). `dismissed` stores the whole query, so an
  Escape-dismissed list reopens on the next letter (:66, :97). Ignore
  Shift and re-anchor on each show; keeping the list closed until the
  trigger is retyped (compare by trigger position) is a product call.
- **Opening a collection shows nothing until the network answers; a second
  press opens a duplicate; offline shows an alert instead of the cached
  copy (opus55 E3).** `[V]` `showCollection` runs the first RPC inside
  `action {}` and creates the window only on success
  (ConversationActions.swift:66-89); the one-window guard (:70) cannot see
  a window that does not exist yet, and failures go to the app-modal
  `showError`. `CollectionWindow.showWindow` already refreshes an empty
  window with "Loading…" and the labelled cached fallback
  (CollectionWindow.swift:147-153, 307-320). Create the window with
  `records: []` and the source, register it, and show it immediately.
- **In the member roster, Return does nothing after typing a name until a
  row is arrowed to (opus55 E smaller items).** `[V]` `updateMatches`
  deselects instead of selecting the first match
  (MemberRosterWindow.swift:127-138).
- **Add Account: Return does nothing, errors silently replace the
  guidance, and a cancelled browser sign-in shows the raw error (opus55
  F10).** `[V]` "Continue in Browser" has no key equivalent
  (Onboarding.swift:37, 72). One grey `status` label carries guidance,
  progress and errors (:36, 123, 135, 156, 163), and failures are never
  announced. Cancelling browser sign-in shows the raw framework error
  (:139, :156), and starting a second sign-in silently ends the first
  (App.swift:334, Onboarding.swift:557). Make Continue the default button,
  give errors their own announced line, and map a cancellation to a plain
  sentence.
- **The menu bar item's New Window and Settings… do not activate
  Nevermore (opus55 F8).** `[H]` NativeShell.swift:97-100;
  App.swift:283-288, 337.
- **A Dock click with every window minimized opens a new window instead of
  restoring the minimized one (opus55 F9).** `[H]` App.swift:197.
- **A one-window first run (opus55 F idea 3).** No empty "No Account"
  window behind Add Raven Account, and an "Add Account…" button in the
  empty state.
- **End and ⌘↓ in the transcript return to the live edge (opus55 C idea
  3).** Override `scrollToEndOfDocument`/`moveToEndOfDocument` in
  `TranscriptView`; no menu key equivalent, because ⌘↓ belongs to the
  composer.
- **Give the unread divider a count (opus55 C idea 4):** "12 new messages
  since 14:05".
- **Go ▸ Next/Previous Mention of Me in this conversation (opus55 C idea
  5)**, flagged per entry in `TranscriptAccessibility.refresh()`.
- **Keep refined Search results visible, dimmed, while the new query
  loads (opus55 E idea 4).** `run()` clears them (SearchFeed.swift:188).
- **Offer Discard on the transcript's blocked send (opus55 B1
  remainder).** Parked sends draw as blocked ink at the end of the
  conversation (ConversationWindow.swift:1198; InkPlan.swift:65-71). #242
  adds Discard… to the Outbox only; offer it on the blocked send too,
  keeping Copy.
- **Smaller UX and accessibility defects re-confirmed by the opus55 status
  check.** Older entries the first consolidation dropped; fuller text in
  `git show 94b60cb:ANALYSIS.md` (old §3.5 and §6.4). Line numbers are on
  `94b60cb`.
  - VoiceOver message actions use the text caret, not the rotor position,
    so Reply can act on another message
    (TranscriptAccessibility.swift:127-129). `[P]`
  - The lit raven (a waiting mention) is missing from the sidebar row's
    VoiceOver label (ConversationShell.swift:215-222).
  - File drops are refused without feedback while editing a message; the
    paste path explains why (ConversationNativeWindow.swift:40-47).
  - Typing while the transcript has focus moves the composer caret to the
    end; only the first keystroke is affected now
    (ConversationShell.swift:486-494).
  - "Add Members…" throws "Too many choices" above 500 users and has no
    search, and Forward silently stops at 500 conversations
    (ChoiceSheet.swift:171-173; ChannelManagement.swift:62-65;
    ConversationActions.swift:8). Model the picker on the roster sheet
    (#50).
  - A failed Search tab needs Return to retry. Add a visible Retry to its
    empty state and footer, keeping criteria and selection, and keep the
    other tab's results visible.
  - Help ▸ Raven Documentation opens the GitHub repository root
    (App.swift:544).
  - `showError` puts the whole text in the alert title when there is no
    early sentence break (App.swift:345-348).
  - Theme editor: the ornament Position popup does nothing for scanlines
    and aurora (ThemeEditor.swift:480-487; their drawing ignores `anchor`,
    OrnamentShapes.swift:22, 27, yet the audit groups by it); the editor
    snapshots whole preset lists on first edit (ThemeEditor.swift:84-94,
    455-459, 499-503), breaking "left-alone fields follow preset
    updates"; the ornament opacity slider has no value readout; the
    low-contrast warning is not announced.
- **An outbox whose rows are all unreadable says it is empty (opus55 B2
  follow-up, after #229).** `[V]` (code reading), small. After #229,
  `OutboxWindow` picks its empty state from the readable operations alone,
  so when every pending row fails to decode the window shows "No Queued
  Messages" while its status line says rows could not be read. Show a
  distinct state when the unreadable count is above zero. Acceptance: an
  Outbox self-check with one undecodable row and no readable ones shows
  no "No Queued Messages" text and keeps the warning. Applies once #229
  merges.

## 1.6 Missing features and Raven workflows

- **Notification actions, sound, a denied-permission state, and offering
  notifications in context.** See 1.1 item 6. Turning on notifications
  swallows a denied permission: the checkbox stays on and nothing arrives
  (Onboarding.swift:452-454 on `94b60cb`); show the state and a button to
  open System Settings. Chat notifications are off by default and nothing
  offers them, so the first background update offer is usually the first
  permission prompt, out of context (AppUpdateController.swift:108-111),
  and a Don't Allow there later silences chat notifications while the
  Settings box stays on. After the first successful refresh, show a
  one-time inline notice "Show notifications while Nevermore is open? Turn
  On · Not Now", and show the authorization state in Settings (opus55 F
  idea 4).
- **Withdraw delivered notifications once a conversation is read, here or
  on another device (opus55 F idea 1, A idea 1).** Remove notifications
  with `threadIdentifier == "<account>-<channel>"` when `track_visit`
  succeeds or the unread count reaches 0. For reads on another device,
  `raven:unread_channel_count_updated` arrives with
  `event_type "track_visit"` and the reader as `sent_by`: advance
  `lastSeen` and remove the delivered notifications at or before the
  watermark (store `creation` in `userInfo`). Keep the rule a pure
  predicate in Core (`NotificationPolicy.withdrawals`).
- **Show the reply count on the "View Thread" pill (opus55 V13 follow-up,
  after #243).** #243 (open) adds the pill under thread roots without a
  count. Message rows carry none, and `get_all_threads` returns
  `reply_count` only for threads the reader is in (as Home uses it).
  Verify a per-root count source first, then show "N replies".
- **List unread and mentioned conversations in the menu bar item and the
  Dock menu (opus55 F idea 2).** Up to five, with counts and the raven eye
  for mentions, plus a dot on the template icon when the Dock would badge.
- **Snooze presets for reminders (opus55 E idea 5).** 1 hour, 3 hours,
  tomorrow 9:00 and next Monday 9:00 in the site timezone, in the
  Reminders Actions sheet and on Home's Later rows, from a pure Core
  `ReminderSnooze.presets(now:timeZone:)`.
- **Show More Links (opus55 E idea 3).** `search_links` pages with
  `start_after`, but the Links tab stops at 50 (SearchView.swift:800-801).
- **Option-Return and Option-double-click open a new window from Search
  results and Home rows (opus55 E idea 2)**, as collections already do.
- **Composer helpers (opus55 D ideas 1-5).** `:` emoji shortcode
  suggestions after two or more characters at a whitespace boundary (so
  "10:30" and "https:" do not trigger), fed by Unicode shortcodes and the
  custom emoji page. Quote Selection in Reply (⌘'): set `replyTo` to the
  selected message and insert the selection, spoilers masked, as a
  blockquote. Markdown list continuation on Shift-Return from a pure Core
  `MarkdownListContinuation.lineBreak(source:caret:)`. "Format as Code
  Block?" after a code-like paste (fixed-pitch RTF or consistent
  indentation), as one undo step. `/poll Question?` and `/status Lunch`
  slash shortcuts that open the poll sheet or the status prompt prefilled.
- **Show large photos instead of refusing them (opus55 A6 remainder).**
  The thumbnail path refuses images over 32 MB, 20,000 px or 40 MP
  (Session.swift:1126-1160), so a 48 MP phone photo never previews.
  Subsample large JPEG and HEIC images with ImageIO
  (`CGImageSourceCreateThumbnailAtIndex` with a maximum pixel size)
  instead. #226 only remembers the failures; it does not subsample.
- **Find cached files by name offline (opus55 B idea 4).** Index
  attachment names in the local FTS body, so a cached File or Image
  message is found by its file name, not only its caption.
- **Render custom emoji in message bodies and reaction chips.** Bodies show
  `:name:` because the renderer skips `data-type="customEmoji"` nodes
  (RichTextAdapter.swift:369-370 on `94b60cb`), chips do the same, and
  custom-emoji chips cannot be toggled by clicking (`isUnicodeReaction`
  gates clicks). Extend `InlineImagePresentation.embed` to custom-emoji
  image nodes with the existing bounded path, for parity with Raven web
  (re-confirmed by the opus55 pass; also 2.3).
- **Typing indicators.** Opt-in, receive-only. Handle
  `raven_channel_typers` before the reconciliation fall-through, and join the
  open-doc room or ask with `raven_channel_get_typers`. Expire names and
  clear on switch, revocation and disconnect. Prototype a fixed-size label;
  no focus or scroll changes.
- **Presence beyond DM rows.** Member lists, message headers, profiles and
  Search's People rows do not refresh on presence.
- **User profiles.** View on avatar click; edit your own name, photo and
  status.
- **Channel settings.** Rename, description, type, delete.
- **Workspaces and a channel browser.** Browse, join, leave.
- **Custom emoji upload and delete.**
- **Thread inspector reply composer.** The thread pane lists replies but has
  no composer, unlike Raven web's ThreadDrawer. (`ThreadInspector.swift`.)
- **Per-channel notification level** in the UI.
- **Attachment contact sheet.** Arrow navigation across one Raven batch in
  the File inspector, with a "3 of 8" position.
- **Open a pasted Raven message link in Nevermore.** Add a Go command that
  matches the configured origin, resolves through an authorized read and
  reuses the anchor route.
- **Save the files in one message batch together.** The pinned Raven batch
  endpoint returns a ZIP; reuse the bounded authenticated download and
  atomic export, and report which files reached disk.
- **Mac-native expectations.** A native Share action for message text;
  URL-scheme deep links; drag a message out as text and link; system
  text-size scaling; more VoiceOver rotors; Quick Look in Home's Recent
  Files; Open Recent; a compact sidebar; sidebar type-ahead; syntax
  highlighting and Save As in the code reader; progress for uploads and
  large downloads; ⌘C and drag for selected rows in Search results,
  collections and the Outbox, as plain text plus the message link (opus55
  E idea 1); Share, Look Up, Translate and Services on a right-clicked
  link or selection in the transcript (the rest of opus55 C3's proposal;
  #241 adds only Open Link, Copy Link and Copy Email Address).

## 1.7 Aesthetics plan

**Sweep 1, small and local.** One radius ladder (16 panels, 12 inner tiles,
hover bar and link cards, 8 rows and chips). Sender name `max(13, size - 1)`
semibold; body stays at the reading size. Match the unread divider's
padding to the date divider. Sidebar section headers match card headings
(11 pt bold caps, kerning 0.6). Home row hover alpha 0.09 with a press
state. Themed resting reaction chips with monospaced counts. Theme-aware
day pill. Integral font sizes only. One inset set for the composer rows.

**Sweep 2, a token file.** Spacing 4/8/12/16/24/32, the radius ladder and
type sizes in one place, then migrate the transcript, composer, sidebar,
Home and Search. Search rows on the scale with hover and focused selection.
Code blocks as rounded, theme-colored cards. Give the thread inspector the
parent transcript's reading scale and color roles. One empty-state
component. Focus rings everywhere. Extend the contrast audit to text over
tinted glass and the accent over wallpaper. Mist under the toolbar: in
themed panes, tint the edge treatment from #234 with the top stop of the
theme gradient, so the wallpaper mists under the glass toolbar instead of
turning grey (opus55 idea 7.6).

**Sweep 3.** Attachment lines as cards (icon tile, name, size). Sent link
previews matching the composer's card. An avatar size scale
(20/28/32/44/52). Replace the 7 pt blank-line separators with paragraph
spacing.

## 1.8 Delight and experiments

1. **Typing ravens:** a small raven hops along the composer edge while
   someone types (needs typing indicators).
2. **The Familiar:** the Add Account raven turns its head toward the field
   being edited.
3. **Startle the Roost:** clicking Home's resting ravens when all is read
   sends them up for one beat, with a cooldown.
4. **The Raven's Eye:** a lit eye in the avatar column of messages that
   mention you.
5. **Quoth the Raven:** triple-click the connection dot for one original
   raven line.
6. **Their Morning:** a schedule preset that sends at 9:00 in the
   recipient's time zone, and their local time in DM subtitles.
7. **Summon the Raven:** a menu bar action that flies the newest mention in
   and opens it.
8. **Message notes:** private local notes on any message, separate from
   server Saved.
9. **While You Were Away:** a dismissible card on opening a busy
   conversation.
10. **The Raven Gazette:** Threads as a front page, each thread a story.
11. **Reaction roost:** clicking a chip's count shows who reacted.
12. **Raven phrases:** saved snippets inserted with a `;` shortcut.
13. **Print the Raven:** a typeset PDF of a thread with a masthead.
14. **On This Day:** an opt-in Home module with a message from a year ago.
15. **Roost mode:** a quiet mode that holds notifications and shows a
    sleeping raven in the menu bar until a set time.
16. **Who is around:** an opt-in Home module of colleagues active now, with
    their local times.
17. **Attachment export cue:** a short highlight on the saved-file row, with
    a static state under Reduce Motion, and one announcement.
18. **Seen-by perch:** in a DM, the other person's tiny raven perches at the
    end of the last message they have read. Opt-in, DMs only.
19. **Quill caret:** in ink themes, draw the insertion point as a thin nib
    with a 150 ms ink tail. Plain caret under Reduce Motion.
20. **Dock raven eye:** a custom Dock tile whose raven opens one lit eye
    while a mention waits.
21. **Nevermore countdown:** a scheduled message shows a tiny hourglass
    where it will appear, with "in 2 h" on hover.
22. **Inkwell meter:** a faint fill in the send button that rises with draft
    length and turns amber past Raven's message-length limit.
23. **Restoration feather:** fly one feather from the sidebar onto a
    restored conversation row. Static under Reduce Motion.
24. **Day-ink divider:** a deterministic subtle ink tint derived from the
    calendar date for the day divider and floating day pill.
25. **Account-switch flight:** the old account's perched raven flies off and
    the new account's arrives when a window switches accounts.
26. **Ink-bleed theme cards:** a one-shot ink-bleed edge on gallery cards.
27. **Feather drag cursor** while carrying a sticker or emoji.
28. **Ink anchor for Jump to Latest:** a feather in the gutter at the parked
    position plus a one-shot "Back to where you were".
29. **Inspector reply perch:** a narrow glass-quill composer sliding up from
    the thread inspector footer, with the root message as reply context.
30. **System events as quiet centered ink rules** with a quill mark and no
    actions.
31. **Hover-bar ink blot:** a press leaves a brief wet-ink blot that dries
    into the button highlight.
32. **Quill-underline search hits:** transcript search highlights matches
    with a thin quill-stroke underline instead of a plain background.
33. **Mention flap:** the menu-bar raven flaps once when a mention arrives,
    with no sound and no animation under Reduce Motion.
34. **Catch-up reading with Space:** Space pages down the transcript; at
    the live edge it opens the next unread conversation (Go ▸ Next Unread
    Conversation), and Shift-Space pages back. Space keeps its Quick Look
    meaning when the caret is on an attachment. Newsreaders made this
    classic; it turns catching up into one key (opus55 idea 7.1).
35. **Peek without reading:** Option-hovering a sidebar row shows a small
    popover with the last three cached messages. It sends no `track_visit`
    and changes no read state, so readers can triage without marking
    anything read; cached rows only, no network (opus55 idea 7.2).
36. **Thread preview:** hovering the "View Thread" pill (#243) shows the
    root and the last two replies from cache, plus the reply count
    (opus55 idea 7.3).
37. **Two clocks on hover:** in a DM, hovering a message time shows your
    time and the sender's local time ("15:40 here · 09:40 for Morgan"),
    from the profile's time zone where Raven provides it (opus55 idea 7.4).
38. **A haptic tick when a send lands:** on Force Touch trackpads, a light
    `NSHapticFeedbackManager` `.levelChange` when Wet Ink dries. It follows
    the "Play sounds for sending, delivery and reactions" switch and is
    silent otherwise (opus55 idea 7.5; also listed in 2.5.4).
39. **Live theme preview while browsing View ▸ Theme:** preview each theme
    from `menu(_:willHighlight:)` and restore on close unless one was
    chosen (opus55 F idea 5).

## 1.9 Code health

- `ConversationWindow.swift` and `ConversationShell.swift` hold rendering,
  navigation, actions and layout in one controller. Extract the render
  pipeline into a `TranscriptRenderer` that takes a snapshot and returns an
  attributed string plus ranges; that also makes render skipping testable.
- `AccountSession` cannot be unit-tested: `RavenClient`'s stub-transport
  initializer is internal to RavenProtocol. A package-level initializer
  would let tests drive `refresh()`, `load()`, `event()` and
  `deliverNotification` against a stub.
- Terminal outbox rows are kept forever, and `pruneStaging` decodes every
  draft and send payload after each acknowledged send, so its cost grows
  with the lifetime send count. Prune incrementally on terminal state.
  `deliveredMessageIDs` has no production caller any more (only
  GIFSearchTests), and the staging-byte budget is dead API with no UI.
  Better still, a `staging_refs(stagingID, owner)` table written in the
  same transactions as drafts and sends would make `pruneStaging` a SQL
  anti-join that ignores undecodable payloads and stops growing with
  lifetime sends (opus55 B idea 3; see #229 and #242).
- The German strings file covers only part of its declared scope.
- Sparkle is linked, embedded, codesigned and shipped but never imported:
  about 2.9 MB of dead framework. Owner decision: remove it or wire it.
  Nevermore.entitlements:6 also keeps the `…-spks`/`…-spki` mach-lookup
  exception for Sparkle's installer; remove both together.
- Several sheets call `endSheet` unconditionally; guard
  `attachedSheet === panel`.
- "Open With" computes the app list synchronously on the main thread after
  every Save As; compute off-main or cache, and populate it regardless of
  preview kind.
- `Endpoints.swift`'s RPC inventory omits nine used methods; add them or
  generate the list in CI.
- Store permission hardening: the account and staging directory chmods are
  `try` since e8402ea; only the database file's 0600 still uses `try?`
  (Store.swift:192 on `94b60cb`).
- **Per-window frame autosave keys are never pruned (opus55 F5).** `[V]`
  Each window gets `windowID = UUID()` (ConversationWindow.swift:812) and
  `setFrameAutosaveName("NevermoreWindow-<UUID>")` (:829); only restored
  windows reuse an ID, and only account removal deletes anything. The
  review Mac's container defaults held 78 such keys. Restoration already
  stores `SavedWindowState.frame` and new windows use
  `NevermoreLastConversationWindow`, so drop the per-window name, and at
  launch remove `NSWindow Frame NevermoreWindow-*` keys whose UUID is not
  in `savedWindowStates` (a pure Core helper with a unit test).
- **Make `RichTextCodec.parseCount` an atomic counter (#244 follow-up).**
  It is a DEBUG-only `nonisolated(unsafe)` static, so #244 compiles the
  thread inspector's re-parse check in DEBUG only and prints SKIP in
  Release, and CI's Release self-check skips it. A
  `Synchronization.Atomic<Int>` counter that exists in Release would let
  the check run there.
- Demo and self-check plumbing (re-confirmed by the opus55 pass): a demo
  seeding failure leaves the app running with no window (App.swift:621 on
  `94b60cb`), and under `--self-check` its app-modal alert also prevents
  `exit`, so the run hangs; Mark as Unread called the network in `--demo`
  (Session.swift:1085) and failed with an alert (the pending-send reaction
  half no longer reproduces), which #227 (open, bad-eel-mine) fixes;
  `DemoWire` holds its session `unowned` while delayed tasks outlive it
  (low risk).
- Release tooling: `package-release.sh` accepts only a certificate name for
  `SIGN_IDENTITY`, though `resolve-sign-identity.sh` exists for ambiguous
  names, and the CI SDK check fails cryptically on a non-numeric version
  (re-confirmed by the opus55 pass).
- Markdown table export: the readable candidate writes `&#124;` once and
  only the discarded `.full` fallback escapes a cell's `|` twice, so there
  is no observable defect; tidy the fallback when touching
  `RavenMarkdown` (downgraded from a bug by the opus55 pass).
- An encode failure in `ThemeManager` wipes all saved theme customizations:
  live in code but practically unreachable (opus55 status check).

## 1.10 Open verification tasks and prototypes

These are acceptance-gated tasks from the walkthrough review. They are not
code changes yet; each needs a fixture or a measured run before building.

- **NM-10, badge freshness through a partial outage and membership change.**
  Hold both attention reads offline while refreshing the permitted channels;
  inspect Home, the Dock and both windows before and after a genuine empty
  response. Add a freshness indicator only if a reader could still mistake
  stale counts for an up-to-date empty inbox. One such case is confirmed
  (opus55 E9, `[V]`): `unread` starts `.null` and is set only by a
  well-formed reply (Session.swift:222, 526-533), and
  `HomeUnreadDigest.make` reads that as no entries (HomeDigest.swift:158),
  so Home says "Nothing unread. The ravens are resting." when the counts
  never loaded. Track whether counts ever loaded and show "Unread counts
  are not available yet" with Refresh.
- **NM-21, refresh the span the reader is looking at after reconnect.**
  Reconciliation reloads the latest page of every open conversation
  (Session.swift:609-612 on `94b60cb`); a window parked on older history
  can miss an edit or deletion in its visible span. Request the authorized
  historical spans with bounded coalescing per account and channel,
  preserve view position and do not send a visit.
- **NM-Q1, two-account reconnect and revocation in one open window session.**
  Two synthetic accounts with the same channel IDs; open a private thread,
  drop one connection, revoke access on that account, wake and reconnect.
  Verify inaccessible rows disappear everywhere, drafts survive, queued
  messages need review and the other account keeps its state.
- **NM-A1, spoiler drawing under the current SDK.** The Release build warns
  that the nonisolated `drawGlyphs(forGlyphRange:at:)` reads the main-actor
  `veiled` array. Establish which layout paths execute that override when
  drawing, printing and copying; keep the mask correct and the text
  selectable. (Stickers.swift:918-935, unchanged on `94b60cb`.)
- **NM-P1, frame delivery during a mixed-media conversation.** Obtain an
  attributed Animation Hitches trace on reference hardware with matched
  text-only and animated-media transcripts. Scroll, resize a split view,
  type through incoming messages, then idle occluded. Optimize only an
  attributed hot path and replay the identical workload.
- **NM-V1, transcript line length without sacrificing code or tables.**
  Compare prose reading at default and wide widths in Classic and a textured
  theme. Prototype a readable measure for prose with attachments, code,
  tables and the composer still using the available width.
- **NM-16, the first glance at Home.** Test a compact header and common
  alignment for titles, counts and secondary actions; favor unread and
  pending work first. Compare Classic and Nevermore at 650, 1080 and 1400 pt.
  Known details, re-confirmed by the opus55 pass: Home's Unread row shows
  "# design" beside a lock tile for a private channel (opus55 V6), and a
  fresh account's Home shows four empty modules, each with a paragraph of
  instructions; collapse them into one getting-started card.
- **NM-26, composer controls against the actual glass surface.** Measure
  active and inactive windows and enabled controls at light and dark theme
  extremes, with and without Increase Contrast. Use a legible foreground or
  a quieter material for the failing roles. (Colors unchanged on
  `94b60cb`.)
- **NM-06, pane focus restoration before changing the Tab loop.** Capture
  forward and backward focus across Home, Search, transcript, composer and
  thread inspector, with ordinary navigation and Full Keyboard Access.
  Change the routing only where focus is stranded or fails to restore.
- **NM-07, the Search filter row at a narrow width.** The row clips
  "Mentions Me" under the sort popup at the default width (seen at 1080 pt,
  opus55 V7); let it scroll or move the popup to the group header line.
  Likely cause: `rebuildChips()` changes the chip width without
  invalidating the overflow layout, which runs only in
  `SearchView.layout()`.
- **The theme gallery is one accessibility element (opus55 status
  check).** Live in code but probably benign: check with Accessibility
  Inspector that VoiceOver reaches each card, then close the entry or
  expose the cards.
- **The update panel is sized once (opus55 status check).** A longer status
  line could clip its controls; live in code, possibly benign. Check with
  the longest status text before changing it.
- **NM-F1, pin one recurring search to Home.** One opt-in action on a saved
  search that reuses its per-account ID, with no background requests or read
  receipts just from displaying the shortcut.
- **NM-17, a one-step return after Jump to Latest.** Save a single-use
  return point (message ID and viewport offset) scoped to the window and
  conversation; restore after new arrivals with a nearest-survivor fallback.
- **NM-D1, a manual reading bookmark.** "Hold My Place" in the message menu;
  a stationary feather marks one message and a keyboard command jumps back.
  Store only account, channel and message identifiers in window memory.
- **NM-18, hold outgoing messages.** An account-scoped, durable hold that
  pauses outbox POSTs until resumed, with a clear exception for a POST
  already underway. Settle the frontmost flush question first.

---

# 2. 2026-12-01 passes (bad-eel)

Baseline `94b60cb` (v0.3.3). `swift test` green (414 tests, 34 suites);
a debug `scripts/build-app.sh --debug` build succeeds. The pass combined a
full read of the session, store, transcript, composer, Home, Search, shell
and theme paths with bounded read-only LongCat 2.5 audits. Three small
changes have pull requests; the rest of the findings are folded into
section 1.
A second concurrent sweep on the same baseline is recorded in 2.5.

## 2.1 Implemented

| Finding | Pull request |
| --- | --- |
| Compact transcripts showed no time on a continued message, even on hover or with the caret on the row | #210 |
| Home's Later card could show stale drafts while Home was visible in another window | #214 |
| Search rows did not pick up a photo or presence change; `reset` kept the previous account's selection key | #220 |

## 2.2 New findings folded into section 1

- **"Who Has Read This?" is unbounded** (1.2). `ConversationActions.swift`
  joins every reader into one modal line.
- **The window subtitle is empty for DMs and thin for channels** (1.5).
  `ConversationShell.swift` `updateWindowTitle()`.
- **A render reads and sorts 5,000 rows per window per event** (1.3).
  `Session.cachedMessages(channelID:limit:)` is called with `limit: 5000`
  from `ConversationWindow.render()`.
- **Compact mode's missing time** is fixed by #210; the narrow gutter scales
  with the reading size and the time shrinks to fit, so it never collides
  with the text.

## 2.3 Still open from earlier passes

These were re-checked on this baseline and remain live: failed transcript
loads (1.1 item 3), first-unread anchoring (1.1 item 5), Reduce Transparency
and the key-view loop (1.5), the theme editor clipping (1.4), Onboarding and
Account Preferences theming (1.4), custom emoji rendering in message bodies
(`RichTextAdapter.swift` skips `data-type="customEmoji"` for inline images),
Search's failed-tab Retry.

## 2.4 Novel ideas added

Items 23-31 in 1.8 are new from this pass.

## 2.5 Second sweep of 2026-12-01 (autolink, threads, System gating)

Source: a concurrent `bad-eel` worktree's `tmp.md`, merged here. Baseline
`94b60cb` (v0.3.3). Method: a full read of the post-0.3.3 surface (Markdown
editor and inline composer, link-preview cards, slash shortcuts, mention
popover, inline YouTube, notification routing), plus three bounded LongCat
2.5 audits; each helper claim was checked against the current code before it
was kept. The Markdown audit was lost to a stalled request and produced
nothing beyond the implemented autolink gap.

### 2.5.1 Implemented

| Finding | Pull request |
| --- | --- |
| Markdown drafts sent plain web addresses, contradicting the documented composer contract | [#218](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/218) adds `RichDocument.linkingWebAddresses()` at the authoring boundary (inline composer, expanded editor Use Text, `Draft.validatedHTML()`); code, existing links, mentions, custom emoji and spoilers stay untouched, and the durable source is unchanged. 420 tests / 35 suites; GLM round 2 clean. |
| A single permission-denied thread read left the thread revoked for the whole session | [#228](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/228) derives thread permission from root revocations through a tested `ChannelPolicy.permittedThreads`, clears stale denials for the session's open thread rooms, keeps fresh revocations and directly revoked candidates out (so server-deleted threads cannot accumulate as permitted), and refreshes socket rooms after access changes. 415 tests / 34 suites; GLM rounds' stale-root, nested-thread, fresh-revocation and room-scoping findings addressed or documented (`27082ac`). |
| Format ▸ Write in Markdown kept its title in Markdown mode | [#230](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/230) names the mode the command enters, validated in the shell path that actually runs. `--composer-self-check` PASS, 0 failures; GLM clean. |
| React/Reply/Reply in Thread were offered on System events, and menu validation skipped its message rules | [#237](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/237) hides those hover buttons on System rows and lets `validateMenuItem` own availability for message commands. Full `--demo --self-check` PASS, 0 failures with four new checks. Note: Appendix A's #169 row says the hover bar was already gated; it was not, which is why this PR exists. |
| Copy Message Text / Copy Transcript dropped a captioned file's name | [#238](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/238) keeps the caption and appends `[Attachment: name]`. Full `--demo --self-check` PASS, 0 failures with a captioned-file fixture. |

All five pull requests were open and mergeable at the time of writing. The
Mac check runner lost its graphical login during this pass, so their
`Native Mac checks / test` status reads failure after a few seconds with
"This runner's account has no GUI login"; that is an infrastructure
failure, not a test result. The GLM reviewer job still ran and its rounds
are recorded above.

### 2.5.2 Session and realtime findings still open

- **`refresh()` is still not serialized.** `markUnread` calls it directly
  (Session.swift:1086) and mutation error paths call it at :1118/:1124
  while `requestReconciliation`'s worker may be awaiting it at :608. Both
  interleave on the MainActor and publish `revokedChannels`, `channels`,
  `unread`, `readOnly` and `state` after awaits, with none of the epoch
  guards `load` has. An older pass can undo a newer revocation or publish
  stale lists. Chain refreshes through one task and drop stale publishes.
  The opus55 pass found the overlap routine: at every launch with restored
  conversations, `start()`'s refresh overlaps the activation refresh
  (App.swift:175-177), and `markUnread`, `mutate` and `mutateResource`
  refresh outside the worker.
- **Wake can reconnect the socket with a dead token.** The wake handler
  calls `realtime?.connect()` (App.swift:171); `RavenRealtime` authenticates
  with its stored `accessToken`, and `ensureRealtime` recreates the socket
  only when the Keychain token differs (Session.swift:557). With no open
  conversation, `reconciliationTick` returns early and no HTTP read
  refreshes an expired token, so the socket loops on a stale bearer token
  and notifications stop until a window opens. Refresh once on wake before
  reconnecting, even with empty interests.
- **Store creation and Keychain reads run on the main actor at launch**
  (`AccountSession.init`; App.swift:158-161 starts accounts in sequence).
  Several accounts or a large store block the main thread during migration.
  The download purge runs there too (opus55 status check).
- **`ensureRealtime` swallows Keychain errors** (Session.swift:557): a
  locked keychain leaves the socket down with no diagnostic.
- **Presence writes can land after `stop()`** (Session.swift:419-423):
  the untracked Task mutates presence flags after its await and `stop()`
  does not cancel it.
- **`memoryMessages` is unbounded when history retention is off**
  (Session.swift:553 prunes only when retention is on, but then the memory
  cache is the only history). Prune to active interests either way.
  Consolidated into 1.3 "Memory grows with every channel ever opened".
- **A notification batch is claimed before presentation is known**
  (Session.swift:1384); if `willPresent` suppresses it, the catch never runs
  and that batch never notifies.
- **A successful socket connect overwrites a failed refresh's state**
  (Session.swift:575), showing Live with empty or stale channels.

### 2.5.3 Transcript, menu and copy findings still open

- **Load Earlier can discard the page it just fetched.** The upper bound is
  recorded only when `messages.count >= 500`
  (ConversationWindow.swift:2012), but `MessageWindow.bounded` also caps the
  window at 4 MB, so a long channel can render fewer than 500 rows. The
  next render recomputes `suffix(500)` and drops the older page. Track the
  loaded upper bound independently of row count, with a byte-bounded
  fixture. The older "Load Earlier from the bottom can drop the last 100
  rows and move the reader up" entry points at the same line and was
  re-confirmed live by the opus55 pass; check both with one fixture.
- **A multi-message selection is restored by raw offset**
  (ConversationWindow.swift:1207,:1447), so a delete or pagination above it
  shifts the selected text onto different content. Anchor ranges by message
  id plus offset, or collapse first. Go ▸ Next/Previous Message makes this
  common (opus55 C6, `[V]`; the Space beep `[H]`): `move(forward:)`
  (TranscriptAccessibility.swift:196-203) and `scrollTo(_:)`
  (ConversationWindow.swift:1708) select the whole message, which opts out
  of #145's caret anchoring (a non-empty selection is restored by raw
  offset, :1445-1446) and breaks Space Quick Look. Place a caret at the
  message start and announce its label, or anchor ranges as (id, offset,
  length). For arrivals (search result, quote click, File panel Show
  Message), mark the message with a fading accent wash instead of
  selecting the whole range, static under Reduce Motion (opus55 C idea 1).
- **`editLastOwnMessage` edits off-screen** (:1842): it selects the last
  own Text message without scrolling it into view.
- **The hover bar survives removal of its message**
  (ConversationWindow.swift:1451): when a render drops `hoveredMessageID`
  from `messageRanges`, the bar stays at its old frame and its buttons
  no-op. Hide it there. The same render path leaves a stale bar over the
  wrong message (opus55 C5, `[V]`): after a reflow, render updates only
  `hoverMessageLocation`, and `updateHover` returns early when
  `hoveredMessageID == entry.1.id && hoverBar.superview != nil`
  (ConversationShell.swift:1115 on `94b60cb`); the bar is only ever hidden,
  not removed, so after the first hover that holds. When a reaction chip
  appears on the message above the hovered one, the bar sits over the
  other message while its buttons act on the hovered one. #212 (merged
  `8f3d173`) re-places or hides the bar from the content view's layout
  callback, which covers resizes, reading-size and theme changes but
  probably not a render-only reflow (`[H]`). At the end of render,
  re-place the bar over the hovered message's new range or hide it,
  comparing frames, not only IDs.
- **VoiceOver advertises Reply while an edit is open**
  (TranscriptAccessibility.swift:138): add `owner.editing == nil` to
  `canPerform(.reply)`.
- **Product decision: editing non-Text messages.** Edit is offered for any
  own message. For a Poll, `text` carries no editable body; for a File or
  Image, `text` appears to hold the caption and editing it may be
  legitimate. Restrict Edit to Text only if caption editing is meant to stay
  impossible; otherwise special-case Poll. Ask the owner (section 3).

Performance work still open: reply quotes resolve with an O(n) scan per
reply (ConversationWindow.swift:1339; build an id map per render);
`previewableLinks` is O(L²) per keystroke (ComposerLinks.swift:204, use a
set); `stagedByteCount` stats every staged file on the main thread during
render (TranscriptMedia.swift:79, capture at staging);
`TranscriptAccessibility.valid` scans `messageRanges` per candidate
(TranscriptAccessibility.swift:87, snapshot on refresh);
`TranscriptViewportKeeper.place` lays out the whole container every frame
(TranscriptViewportKeeper.swift:100, restrict to the visible band or
coalesce during live resize).

Deferred after two consecutive minor-only review rounds on #228:
`refresh()` calls `updateRooms()` unconditionally, relying on
`RavenRealtime.setChannels` emitting only membership deltas; a last-applied
room cache in `Session` would remove that cross-file invariant. The
`ChannelPolicy.permittedThreads` doc should also state explicitly that a
denied intermediate thread does not by itself revoke its recorded children;
only a root revocation or the candidate's own ID does.

### 2.5.4 UX, accessibility and ideas added

- Reduce Transparency, reaction keyboard/VoiceOver actions, inline GIF
  descriptions, roster label count, VoiceOver saved-search removal and the
  File panel filename remain open; see 1.4, 1.5 and the items above.
  Compact continuation times were fixed by #210 and the rotor text for
  empty-HTML messages by 4935eb4 (opus55 status check).
- Saved searches still cannot be renamed (SearchSideColumn.swift:86); the
  typed store makes this small.
- Outbox Cancel Send still discards text instead of taking it back
  (OutboxWindow.swift:279-292).
- Home's Later module still omits scheduled messages (HomeFeed.swift:28-47).
- The composer font remains fixed at 14 pt while ⌘+/⌘− changes reading size
  (ComposerStructure.swift:63).
- New product ideas beyond 1.8: message spotlight (⌘⇧F), wet-ink send
  state, channel pulse on a lull ending, a gutter feather marking the
  parked reading position, a haptic send tick (now 1.8 item 38), ⌥⌘T theme
  cycling, a stable per-conversation accent, a draft version timeline,
  quiet compose, and an on-this-day ink mark in the day divider.

### 2.5.5 Verification for this sweep

- Baseline: 414 tests / 34 suites; packaged `--demo --self-check` PASS, 0
  failures.
- #218 420 tests / 35 suites; #228 415 / 34; #230, #237 and #238 414 / 34.
  #230 ran `--demo --self-check --composer-self-check`; #237 and #238 ran
  the full `--demo --self-check`; all PASS with 0 failures on their final
  revisions.
- GLM rounds: #218 round 2 (`aaaa36c`), #230 (`75b6bb3`) and #237
  (`852e4b1`, re-run after merging main) found nothing actionable. #218
  round 1's case-sensitivity finding, #228's stale-root, nested-thread,
  fresh-revocation and room-scoping findings and #238 round 1's
  filename-boundary finding were fixed or documented (`27082ac`). #228's
  later rounds also added a fresh-revocation candidate exclusion, a stricter
  directly-revoked contract, a read-only room guard and an explicit
  ancestry-depth boundary with tests. #237's first round and #238's second
  round exposed inline suggestions that Forgejo could not deliver (the job
  log records `Inline suggestions skipped` / `404 page not found`), and
  #228 saw reviewer runs fail on Z.ai's output limit before retrying; those
  reviewer-integration gaps are reported, not treated as approval.

---

# 3. Questions for the owner

1. **Background send retries (§3.4):** was `if NSApp.isActive` in #14
   deliberate? If not, retry in the background with per-operation backoff.
2. **`clearHistory()` (§3.2):** should projections survive, as the comment
   says?
3. **Errors (§6.3):** keep app-modal alerts as DECISIONS says, or route
   failures whose window is still current to the window's status row or a
   sheet?
4. **Unread boundary on Jump to Latest:** `TranscriptReadPosition.caughtUp()`
   sets the boundary to the frontier, which is nil when nothing has been
   observed yet; `resolvedVisit` stays true, so the divider will not return
   for that position. Keeping
   the old boundary instead would show later-loaded rows as unread although
   the reader jumped to the latest. Which is intended? If the old boundary
   should stay, the change is `if let frontier { boundary = frontier }`
   (TranscriptReadPosition.swift:118-121) with a unit test in
   `TranscriptReadPositionTests` for Jump to Latest before any row arrives.
   NM-17 (§9.2) would add a return point to the same action.
5. **Notification previews (§7.1):** which preview levels to offer, and the
   default. #88 offers three and keeps the generic body as the default.
6. **Favorites shortcuts (§6.5):** ⌥⌘1-9, or move collections off ⌘1-⌘6?
7. **Spotlight:** still out of scope?
8. **Adding an account (§3.5):** signing in to another account switches the
   most recently created window (`windows.last?.use(session)`, App.swift:280
   on `94b60cb`, still live). Should it switch the frontmost window, or
   open a new one?
9. **Draft pencil and muted bell (#100):** one slot after the title shows
   the pencil when a muted conversation has a draft (VoiceOver says both).
   Keep that, or show both marks?
10. **Empty composer chrome (1.4):** ComposerSizingSelfChecks.swift:20-21
    pins the three-line empty composer with an always-visible formatting
    bar as intended. Keep it, or show the bar on focus or when the draft
    has text?
11. **CI runners (9.6):** the native `test` job completes only on the
    runner with a graphical login; the v13.2.2 runners fail in seconds.
    Restrict the job to GUI-capable runners by label?
12. **Remote images in received link previews (1.2, opus55 B6):** gate the
    `og:image` fetch (for example behind the link-preview setting), or
    correct PRIVACY.md:18 to say they load?

---


---

# 4. Checked and rejected

So these are not raised again.

- "Search shows 'No messages match' while the server search is still
  running": an earlier pass could not reproduce it, but `showCached` has
  published `.loaded([])` for an empty cache since #49, so the empty state
  could show "No messages match" while the server search was in flight.
  #115 keeps the tab loading until the server answers and documents
  `fromCache` as result-set-wide.
- "Attachment names show percent escapes": `URL.lastPathComponent` decodes
  them, and `URL(string:)` accepts spaces on macOS 14 and later (tested).
- "UpdateNoticeView leaks its observer": it uses the selector-based
  `addObserver`, which is removed automatically.
- "Older drafts fail to decode": `Draft.attachments` and `caret` exist since
  the first commit (142d120).
- "Saved searches without `savedOnly`/`mentionsMe` are dropped": both keys
  exist since the first Codable version (e5e4207).
- "Per-byte response reading is a major cost": about 10 ms per MB on the
  client actor (§4.5).
- "A malformed presence payload marks the user inactive": `JSONValue.bool`
  is non-optional and false for a missing key, unchanged behavior; Raven
  always sends `active`.
- "Taglines in the Theme menu": the owner wants no theme taglines in the UI.
- "Make errors window-modal": conflicts with DECISIONS; asked in §11 instead.
- "`reveal()` routes around the revoked-channel guard" (review of #37):
  `open(session:channel:anchor:)` never checked revocation; the guard is in
  `CollectionWindow.open()` before either path runs, and notification
  responses only resolve channels in `session.channels`.
- "The presence self-check asserts before the main-queue refresh runs"
  (review of #39): posting on the main thread to a `queue: .main` observer
  runs the block before `post` returns, and the row's accessibility label is
  set statically in `configure`, so the passing check proves the refresh ran.
- "`.bool` won't fire for a number-encoded `is_edited`" (review of #59):
  `JSONValue.bool` (RavenProtocol/Models.swift:29) is true for a non-zero
  number and for `"1"`/`"true"`; SwiftyJSON is not used.
- "`notifiedIDs` mutations race across suspension points" (review of #56):
  `notifiedIDs` and `deliverNotification` belong to the `@MainActor`
  `AccountSession`, not to `TimestampEnvironmentObservation`, so they resume
  on the main actor.
- "Mention HTML inserted into Markdown source is not escaped" (review of
  #55): it is built by `RichTextCodec.html`, which escapes every text node
  and attribute value through `RichTextCodec.escape`.
- "The sidebar's delayed open can open a different conversation after rows
  move" (review of #48): a reload re-selected the conversation already
  shown, so a matching index landed on it and the open did nothing. The real
  defect was that the reload dropped the arrowed selection; #48 fixes that.
- "The Services skip fails if `NSApp.servicesMenu` is another instance"
  (review of #63): MainMenu.swift:50-53 registers the same `NSMenu` it
  attaches.
- "NSTableView sends its row action for keyboard selection changes, so each
  arrow press opens a conversation at once" (review of #48): it sends the
  action for clicks only. The self-check feeds a real key event through
  `NSTableView.keyDown` and asserts the shown conversation is unchanged
  right after the press; it passes locally and in CI.
- "Home is inaccessible by Tab" (walkthrough review): did not reproduce.
  With ordinary Tab the route was sidebar and toolbar search; with Full
  Keyboard Access, Tab reached Home's controls (NM-06, §6.6).
- "A line starting with `--` need not be escaped" (review of #47): a line
  of `--` under paragraph text is a setext heading underline, so the escape
  is needed there; `--x` gets a redundant but harmless backslash.
- "`memoryMessages` should keep `suffix(1500)` instead of `prefix(1500)` on
  older loads" (2026-11-18 helper review): the older window is deliberately
  kept because rendering slices around `historyUpperID`, and the dropped live
  tail is reloaded by the next reconciliation. Not a defect.
- "`Dictionary(uniqueKeysWithValues:)` at Session.swift:583 can trap on
  duplicate message IDs" (2026-11-18 helper review): reversed by the
  opus55 pass (A5). With history retention off, `flush` appends
  acknowledged rows without deduplicating (Session.swift:975 text, :956
  GIFs on `94b60cb`), so a re-acknowledged send (the server returns the
  existing row for a retried `client_id`, RAVEN-RESEARCH §4) duplicates a
  row and the next `load()` traps at :665. Fixed in #224 (open, not
  merged).
- "Deletion reconciliation drops a row tied on the page's oldest
  timestamp" (helper review, Reconciliation.swift:16): Raven's
  `get_messages` orders by `creation desc, name desc` (chat_stream.py), the
  same `(creation, id)` tuple `observedDeletions` uses, so every cached row
  at or above the page's lowest tuple is in the page unless deleted. Holds
  while Raven names compare the same in MariaDB and Swift (lowercase
  hashes).
- "Collection selection restore by `name` picks the wrong row" (review of
  #84): every collection lists one doctype, whose `name` is its primary key.
- "The notification raw-content fallback leaks spoilers" (review of #88):
  the fallback runs only for empty `text`; for Image, File and Poll rows
  `content` is Raven's derived teaser (file name, poll question).
- "`updateRooms()` is skipped when access returns" (review of #93): the
  observer's guard is `!added.isEmpty || !removed.isEmpty`.
- "Escape with marked text may never reach `super`" (review of #106):
  `ComposerView.keyDown` falls through to `super.keyDown`, and nothing in
  the view overrides `cancelOperation` or `doCommand`.
- "The sidebar's Show Archived Conversations title is static" (review of
  #89): validation checkmarks it, as in the View menu.
- "A top-inserted table row must move into `<tbody>`" (review of #79):
  native header styling reads the cell tag (`NativeTables.swift`,
  `RichTextAdapter.swift`), the codec round-trips an all-`td` row inside
  `<thead>`, a leading `<tbody>` is non-conforming HTML the server parser
  may normalize, and `TableEditorSheet.addRow()` inserts below the
  selection, so `index == 0` is API-only. The placement is pinned by a test.
- "`RavenChannel.id` reads `raw["id"]`" (review of #80): it reads
  `raw["name"]` (`Sources/RavenProtocol/Models.swift:65`), so the
  deep-chain fixture that sets `name` is the correct one.
- "Ancestry deeper than eight is corruption" (review of #80): the visited
  set terminates every walk; only a cycle fails closed. Deep acyclic chains
  are walked to their end, and a missing ancestor ends the walk as open.
  Stale (opus55 status check): #80's uncapped walk did not survive
  integration; on `main` both `isRevoked` and `isArchived` stop at
  `visited.count <= 8` (ChannelPolicy.swift:8, :23), and
  ChannelPolicyTests.swift:43-48, 56-58 pin depth > 8 as fail-closed. See
  1.2.
- "Clearing a collection filter fires `applySearch` three times" (review
  of #82): `CollectionWindow` implements no `controlTextDidChange:` or
  `controlTextDidEndEditing:` handler and the field uses target/action, so
  programmatic clearing runs it once.
- "The File panel and the attachment window close on another account's
  activity" (2026-11-20 pass): both observe `.sessionChanged` with
  `object: nil`, but the observer guards on `active()`, and
  `attachmentActivity` compares `self.isCurrent(session)`. Another
  account's change cannot make it false, so the panel stays open.
- "`SearchThreads.ids` needs a channel tiebreak" (review of #118): the
  thread id is the document primary key, so the same id cannot name two
  different parents; the id tiebreak is the whole ordering guarantee.

From the 2026-12-01 Opus 5.5 pass (section 9):
- "The collection toolbar's Refresh item is re-parented into the
  customization palette": live in code but unreachable, because the
  toolbar never sets `allowsUserCustomization`.
- "`PromisedFileReceiver.Collector.record` can trap when the byte sum
  reaches `Int.max`": not reachable; each copy is capped at
  `maxBytes - totalBytes` (PromisedFileReceiver.swift:246, 255).
- "Home's Customize popover reserves 26 pt per row but draws 24 pt": 24 pt
  rows plus 2 pt intercell spacing; probably not a defect.
- "Edit ▸ Undo does not reach Markdown-mode snapshots": undo is routed
  since #10 (ConversationNativeWindow.swift:14-33) and covered by
  InlineComposerSelfChecks.swift:89-93; probably never reproducible.
- "Notifications held by quiet hours are re-queued" (review of #223):
  there is no re-queue.
- "Build the context menu for the link's message" (review of #241): the
  message commands read `selectedMessage` when they run, so the menu must
  follow the caret; #241 moves the caret instead.

The grouped-reply timestamp audit was stale on `d86965c`. The renderer
records `bodyStart` before appending the quote, so it equals the row start
for a continued message. A native assertion at the first character of the
grouped quote passed without changing production code.

From the 2026-11-23 epic-chicken pass:
- "`ChannelDetails.rows` passes `deleted` as a revoked set": pinned intent,
  not a bug. `ChannelDetailsTests.revokedOrDeletedChannelsExposeNoStaleFields`
  asserts a channel ID in `deleted` yields no rows, and the second
  `isRevoked` call covers the real revoked set, so the two calls are a
  union. No change.
- "`RavenClient` leaks an ephemeral `URLSession`": already fixed —
  `deinit`/`invalidate()`/`revoke()` now tear it down (#117).
- "Menu bar 'Check for Updates…' never becomes 'Update Available…'": already
  handled via `refreshUpdateMenuTitles()` (AppUpdateController.swift:163-167).
- "'Schedule Message' accepts a marker-only draft": already guarded via
  `hasText` (#109).

---

- "One failed `writeHistory` permanently wedges later history writes" and
  "`refreshAfterInflight` returns the shadowed old task": both were false
  positives found on review of PRs #162 and #154 (closed). `Task.result`
  returns a `Result` and never throws, and `if let task` shadows only inside
  the if body, so `return task` already re-read the property.


---

# 5. Working notes for whoever picks this up

- **Concurrent worktrees:** this task ran several agents against the same
  repository at once, and one worktree was shared by more than one agent.
  Check `git worktree list` and `git branch -vv` before committing, and
  prefer a separate worktree (`git worktree add --detach <path> origin/main`)
  over checking out a branch another agent may be using. A copied `.build`
  cache needs its `workspace-state.json` paths rewritten. The opus55 pass
  saw the shared `bad-eel` worktree's branch switched three times under it
  and other agents launching demos from its `build/`, so it worked in a
  private `git worktree add --detach <path> origin/main` with a copied
  `.build`.

- **Opus review verification (63194f6):** each branch ran `swift test` and
  the full `--demo --self-check`. More focus flakes seen while other agents
  drove the desktop: "an open row stays on its message across pointer
  moves and re-renders", "More Emoji… closes the row and opens the full
  picker", "Command-Return keeps its send meaning while suggestions are
  open" and "Shift-Return inserts a line break while suggestions are
  open". Each passed on a rerun.
- **Iterate on one self-check module:** a local, uncommitted
  `if CommandLine.arguments.contains("--<name>-only")` branch in
  `SelfCheck.swift`, placed after the demo window loads, runs one module
  in seconds instead of the whole suite in about fifteen minutes on a busy
  Mac. Remove it before committing.
- **Snapshot a hidden check window:** `bitmapImageRepForCachingDisplay` and
  `cacheDisplay(in:to:)` on the window's content view give a PNG without
  the desktop. The app is sandboxed, so write it under
  `FileManager.default.temporaryDirectory` (the container's `tmp`) and
  copy it out. The toolbar glass is not in the capture.

- **Swift audit verification (63194f6):** `swift test` passed (279 XCTest,
  381 Swift Testing); the Release `build-app.sh` passed with no new warnings;
  `--demo --self-check` ran 1,318 checks with only the three documented
  focus flakes. The follow-up PRs add unit tests for the update monitor,
  resource limit and channel policy, and native self-checks for the muted
  bell, attachment chip and celebration overlay.
- **Build and test:** `swift test --triple "$(uname -m)-apple-macosx26.0"`;
  `scripts/build-app.sh --debug` then
  `build/Nevermore.app/Contents/MacOS/Nevermore --demo --self-check` (hidden
  windows, exit 1 on any FAIL, about five minutes). Use `build-app.sh`, not
  `build.sh`, which opens Finder.
- **New worktree:** clone a sibling's build cache with
  `cp -c -R ../<sibling>/.build/. .build/` and fix the path in
  `.build/workspace-state.json`; a cold build clones GRDB's SQLite.
- **Self-check flakes when another app has focus:** "clipboard commands
  outside source mode…", "Edit menu enables Undo for source changes", the two
  transcript press checks, and the emoji picker sheet checks fail on
  unmodified `main` while another process drives the desktop. "X is stored
  as the chosen theme" fails when another process changes the theme
  defaults. Compare against a `main` run before blaming a change. On CI,
  "menu key equivalents are unique" failed because of system Services
  items until #63.
- **The Services menu is AppKit's:** items added to `NSApp.servicesMenu`
  lose their key equivalents, so tests about it need a fixture menu.
- **Press checks:** a press sent from inside an async self-check runs inside
  a main-queue job, so no main-actor work can run during it; deliver presses
  from the run loop (`RunLoop.main.perform`), as `holdPress` does. Presses
  into a window that cannot become key only focus it; call the view's
  `mouseDown` directly when the check is about the view's own tracking.
- **Popovers and focus:** an `NSPopover` whose content can become first
  responder hands the parent window's first responder to that content when
  it is ordered in (`_setUpFirstResponder`). Lists driven by an editor's keys
  should refuse first responder.
- **Reviews:** add the `zai-model:deep` label (forge label id 18) when
  opening a PR; the forge GLM reviewer edits one comment in place, with a
  `lastReviewedSha` marker.
- **Merging from the shell:** `POST /api/v1/repos/Goodvantage/Nevermore/
  pulls/<n>/merge` with `{"Do":"merge"}` and the token from
  `git credential fill` merges a mergeable PR (an empty 200 response is
  success). The combined commit status endpoint is
  `/commits/<sha>/status`; the GLM check being green only means the run
  finished, so read the PR comments for the actionable count.
- **Merge checks without a worktree:** `git merge-tree --write-tree
  --name-only origin/<a> origin/<b>` exits non-zero and names the files
  when two PR heads conflict (§1).
- **Tracing:** the walkthrough's Instruments Animation Hitches captures ran
  to their time limit, failed to finalize and left large temporary trace
  files (§13.3). Bound every tracer, and use a tool whose writer
  demonstrably stops before repeating that experiment.
- **Performance driver:** `python3 scripts/check-performance.py
  --idle-seconds 300` produces the §13.1 table; the second and third runs
  there used a five-second idle.
- **One interactive demo at a time:** the interactive demo's store
  (`…/Application Support/Nevermore/DemoWire`) takes an exclusive lock, so
  a second interactive demo fails with "This account store directory is
  already open by another store: <full container path>" and leaves the app
  running with no window. A local review build can point the demo at its
  own directory.
- **Window captures for visual review:** `screencapture -l <windowNumber>`
  captures one window, glass included, without focus; popovers are
  separate windows, so they are not in the capture. Setting the theme
  through the `-theme` argument domain at launch writes no defaults. The
  opus55 walkthrough drove the demo with a temporary local tour hook that
  was never committed.
- **The toolbar scroll edge on macOS 26 (V1, #234):** AppKit does install
  an `NSScrollPocket` (780 x 52) on `TranscriptScrollView`, but a view dump
  cannot tell whether it is active: its mask and blur subviews report
  hidden at 0 x 0 even in a probe where the blur visibly works, so judge
  by zoomed captures. By experiment in the running app (local hook), the
  native soft blur appears with automatic insets and a bottom inset of 0
  or 20 pt, and disappears once the bottom inset reaches the composer's
  clearance (161 pt), whether that inset is manual (production) or comes
  from `additionalSafeAreaInsets`. Without effect: `titlebarSeparatorStyle`
  (`.none` or `.automatic`), key or active window, removing Home and Search
  from the pane, hiding the ink and sticker overlays, real scroll-wheel
  events. A standalone probe never reproduced it: it blurred with a split
  view, full-height layout, a container view, a non-drawing TextKit 1 text
  view, manual or late insets, a 160 pt bottom inset, a glass bar,
  overlays and the find bar. So the interaction with the composer's
  clearance is specific to Nevermore's pane; the next bisection step would
  be the composer's content and the views around it. Because the composer
  always needs at least 160 pt of clearance, the native effect cannot
  engage in the transcript as built, so #234 draws an explicit edge: a
  within-window blur and fade (`NSVisualEffectView`, `.withinWindow`,
  gradient mask) shown only over the transcript, without touching
  transcript geometry. Home uses automatic insets with no bottom inset and
  keeps the native effect.
- **Raven realtime facts (pinned source `9b01029a`: raven_message.py,
  utils.py, raven_channel.py, raven_channel_member.py, reactions.py; read
  by the opus55 pass, no live server):**
  - For every non-DM, non-thread message, `publish_unread_count_event`
    sends `raven:unread_channel_count_updated` to `doctype:Raven User`,
    the org-wide room Nevermore joins through
    `doctype_subscribe("Raven User")` (Endpoints.swift:105,
    RavenRealtime.swift:166-168), with `channel_id`, `sent_by` and
    `event_type="new_message"`. `thread_reply` and
    `channel_members_updated` use the same room. A `track_visit` also
    publishes `raven:unread_channel_count_updated`, with
    `event_type "track_visit"` and the reader as `sent_by` (the basis of
    1.6's notification withdrawal).
  - `get_channel_list` returns Open/Public channels the user is not a
    member of, with null `member_id`, `muted` and `allow_notifications`;
    such channels cannot be muted, because `canMute` requires `member_id`
    (ChannelPolicy.swift:72-74).
  - A DM edit emits `message_edited` with `sent_by` = the editor.
  - `raven_mention`'s `channel_id` is the thread ID for thread messages,
    and the event carries `message_id`.
    `raven:unread_thread_count_updated` is listed (Endpoints.swift:111)
    but not handled.
  - A Raven User `list_update` carries `name`.
  - Socket.IO retries every 1.5^n s, capped at 5 s
    (RavenRealtime.swift:75-77).
  - A retried send with the same `client_id` returns the existing row
    (RAVEN-RESEARCH §4), which is how #224's duplicate arises.
- **CI runners (2026-12-01):** the native `test` job completes only on
  runner `ec331b05` (v13.0.0, with a graphical login). Runners `74998ab1`
  and `99b765fa` (v13.2.2) fail in seconds at "Require a graphical login",
  so a job needs re-runs until it lands on `ec331b05` (about 10 minutes
  per run):

  ```
  tea api -X POST /repos/Goodvantage/Nevermore/actions/jobs/<id>/rerun
  ```

  A red native check that fails in seconds is this infrastructure failure,
  not a test result.
- **Build Release before pushing:** `main`'s own push runs all ended at the
  graphical-login step on 2026-12-01, which is how a Release-only compile
  error reached `main` unnoticed (#244). When a change touches `#if DEBUG`
  code or self-checks, also run locally:
  `swift build -c release --triple "$(uname -m)-apple-macosx26.0"`.
- **Leftover test preference files:** test runs before #240 left empty
  `NevermoreUpdates-<UUID>.plist` and `NevermoreUpdateSelfCheck-<UUID>.plist`
  files behind (counts in 9.6). Remove them with:

  ```
  rm ~/Library/Preferences/NevermoreUpdates-*.plist ~/Library/Containers/ch.goodvantage.Nevermore/Data/Library/Preferences/NevermoreUpdateSelfCheck-*.plist
  ```

---



---

# 6. 2026-12-01 pass (bad-eel review)

Baseline `94b60cb` (v0.3.3). A full read of the shell, transcript, composer,
Home/Search/collections, session/store/protocol and theme paths, plus the
packaged demo app's accessibility tree at 1080 x 760. The backlog was a map,
not a source of claims; items were re-checked against the current source.
Tags as above.

## 6.1 Pull requests

| Finding | PR |
| --- | --- |
| Concurrent `imageData(for:)` calls for one picture each fetched it | [#208](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/208) merged (`0e0276e`) |
| Hover bar was not repositioned when a reflow did not scroll | [#212](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/212) merged (`8f3d173`) |
| Clear Formatting left the inline-code background | [#213](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/213) merged (`0354f12`) |
| `lastConversation` was memory only, so Dock reopen landed on Home | [#215](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/215) merged (`db0bad4`) |
| `Session.stop()` left draft and composer caches alive | [#219](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/219) open; GLM clean, native red by the runner outage |

## 6.2 Folded into section 1

- Response and download bodies are read one byte per await (1.3).
- The hover bar follow now requires the pointer to be inside the transcript
  (implemented in #212).
- `lastConversation` is one encoded value that self-heals and is restored
  only when its account loaded (implemented in #215).
- Clear Formatting identifies inline code by a semantic marker with a
  fixed-pitch fallback for pasted or restored runs (implemented in #213).

## 6.3 Novel ideas added

Items 32 and 33 in 1.8 are new from this pass; the rest of the pass's ideas
duplicated items 23-31 and were consolidated there.

## 6.4 Verification

- Every branch built locally (`swift build --triple "$(uname -m)-apple-macosx26.0"`)
  and ran the full suite (`swift test --triple "$(uname -m)-apple-macosx26.0"`):
  414 tests / 34 suites on the base, 415 after the `LastConversationStore`
  test.
- Native self-checks ran per module with a temporary filter: composer,
  layout and lifecycle all passed their new checks. The documented focus
  flakes are in section 5.
- The native CI runner's graphical-login fail-fast (#207) was intermittent
  during the pass; several jobs failed in 3-4 s with no build output, then
  the same branches passed at other times. Local checks are the native
  evidence; the runner status is reported with each PR.
- At the end of the pass the runner's graphical session was down for every
  branch, including `main`. #212 and #213 later got green native checks and
  merged. #219 has a clean GLM review (0 actionable) and the exact CI test
  command passes locally, but its native check stayed red through the
  outage, so it is left open with the runner as the blocker.

---

# 7. 2026-12-01 pass (bad-eel implementation)

Baseline `94b60cb` (v0.3.3). A full read of the session, store, transcript
window, composer, Home/Search/collections, shell and protocol paths, plus
the packaged demo's self-check. Five small changes have pull requests, all
merged; the new open findings are folded into section 1.

## 7.1 Pull requests

| Finding | Pull request |
| --- | --- |
| HTTP 409 was described as "the site is busy right now" | [#209](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/209) merged (`e1f47c7`) — 409 keeps its retryable classification and now says to refresh; `AuthTests` asserts both descriptions. |
| A failed `get_unread_threads` cleared every thread unread badge | [#216](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/216) merged (`844350a`) — assign only on `.loaded`; a Home self-check seeds the map and forces a failed refresh. |
| `loadCachedLatest` never retried a conversation it found empty | [#225](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/225) merged (`4552897`) — record the key only for conversations that produced a message; a Home self-check caches a message and asserts the preview fills. |
| The thread inspector parsed every reply's HTML on each render | [#233](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/233) merged (`140da03`) — read through `session.messageDocument(for:)`; a DEBUG parse counter and a viewport self-check assert a re-render parses nothing. |
| The application menu's Account Preferences and Set Status could be dead | [#235](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/235) merged (`593654b`) — target the app delegate, forward to the active conversation window, and disable when there is none. |

## 7.2 New findings folded into section 1

- **The Code Reader closes on a transient read failure** (1.2).
- **One revoked channel purges every projection** (1.2).
- **Loading older history evicts the live edge** (1.3).
- **Account Preferences can overwrite edits typed during Save** (1.5).
- **Outbox Return can trigger Retry and the table action** (1.5).

## 7.3 Still open from earlier passes

Re-checked on this baseline and still live: `message_deleted` durability
(1.2), the member roster's accessibility count (1.5, 2.5.4), the
4,096-character body truncation (1.2), the failed transcript load (1.1),
first-unread anchoring (1.1), the toolbar scrim (1.4), Reduce Transparency
(1.5), the composer per-keystroke save (1.3), the store's FTS delete scan
(1.3), the 8 MB RPC budget (1.3) and Home's all-six-modules publication
(1.3).

## 7.4 Novel ideas added

Section 1.8 already carries the ink anchor, restoration feather, day-ink
divider, account-switch flight, hover-bar ink blot, inkwell meter,
inspector reply perch and quiet System rules from the concurrent sweeps;
this pass found no further ideas that were not duplicates.

## 7.5 Verification

- Baseline `swift test --triple arm64-apple-macosx26.0` passes 414 tests
  in 34 suites; the packaged Debug app passes `--demo --self-check` with 0
  failures on a quiet desktop.
- Each branch built and ran the full suite. The new Home checks and the
  thread viewport check were observed failing against the unfixed source
  before they passed; the application-menu check ran in isolation.
- The native Mac check runner's graphical-login fail-fast (#207) failed
  every branch in 3-4 s during this pass, so it produced no build result.
  The GLM review job ran; its inline suggestions are not exposed by the
  forge (the action logs "Inline suggestions skipped"), so only its
  actionable count was visible. #209, #225 and #235 reported 0; #216
  reported 1 and then 3 on a merge-only head, none readable.

---

# 8. 2026-12-01 pass (bad-eel-mine)

Baseline `94b60cb` (v0.3.3). A full read of the shell, transcript, composer,
Home/Search/collections, session/store/protocol and theme paths, with the
backlog as a map and every claim re-checked against the current source. The
LongCat 2.5 helper audits were attempted, but the provider was saturated by
concurrent work and returned nothing, so this pass is one read rather than a
helper-checked one. Four small changes have pull requests, all merged; the
new open findings are folded into section 1.

## 8.1 Pull requests

| Finding | Pull request |
| --- | --- |
| Markdown source formatting inserted the selection raw, so `*`, `~`, `&`, `<` and `>` could parse as markup | #211 merged (`eb78b6e`) — adds `RavenMarkdown.literalInlineText`, escapes the selection for every inline command and HTML-escapes the tag-wrapped ones; unit tests round-trip a nasty selection. |
| Queued sends rendered after old rows in an anchor or history window | #222 merged (`4c2ef70`) — append pending sends only when the reader follows the live edge, keeping the pending-row dictionary in sync; a visible-message self-check covers the live edge, a history window and the return. |
| Mark as Unread posted to the demo's nonexistent server, then failed | #227 merged (`82ffcdb`) — the demo returns after the durable local write and recounts through the demo wire; a failed live POST best-effort refreshes before rethrowing; the self-check asserts the unread count. |
| The Code Reader closed on a transient validation read failure | #236 merged (`55b122c`) — a thrown read keeps the block and shows why, revalidating on the next session change; a `readMessage` seam drives the failure in the code-reader self-check. |

## 8.2 New findings folded into section 1

- **Copy Transcript parses every message on the main thread** (1.3).
- **The reading position parses every timestamp on every render** (1.3).
- **`JSONValue.nested` re-decodes its string on every access** (1.3).
- **Formatting commands act only on the first of multiple selections**
  (1.5).
- **Change Time and Edit Reminder always open at one hour from now** (1.5).
- **Window restoration saves only conversation windows** (now part of the
  opus55 F2 entry in 1.2).
- **Thread inspector reply composer** (1.6).

## 8.3 Still open from earlier passes

Re-checked on this baseline and still live: a sustained realtime burst
starving notification delivery (1.2), background outbox retries (1.1 item
7, section 3 question 1), `message_deleted` durability (1.2),
`memoryMessages` eviction (1.3), Reduce Transparency (1.5) and the theme
editor's per-step chrome (1.3, with opus55 F3). The hover-bar reflow
follow is #212 and the compact gutter is #210.

## 8.4 Novel ideas added

Section 1.8 already carries the restoration feather, day-ink divider,
account-switch flight, inspector reply perch and hover-bar ink blot; this
pass found no further ideas that were not duplicates.

## 8.5 Verification

- `swift test --triple arm64-apple-macosx26.0`: 414 tests / 34 suites on
  the base, 416 with the Markdown escaping tests.
- Per-module native self-checks ran with a temporary filter: layout,
  visible-message, message-mark and code-reader all passed their new checks;
  each new check was observed failing against the unfixed source.
- The native Mac check runner's graphical-login fail-fast (#207) failed
  every branch in 3-5 s with no build output; that is the infrastructure
  failure noted in 2.5.1 and 7.5, not a test result. GLM review rounds are
  recorded on each PR.

---

# 9. 2026-12-01 pass (Opus 5.5, opus55 branches)

Review baseline `94b60cb` (v0.3.3); the pull requests were cut from
`origin/main` at `844350a`/`b1a999d`, the tip at the time of the work.
Source: the pass's `tmp.md` (sections 0-8), merged here. That file was
written against the ANALYSIS.md of 24 November (old section numbers,
before PRs #123 to #207 landed), so it also re-checked which older entries
were still live (9.7).

Method:

- **Visual walkthrough.** A debug build of `94b60cb` ran the interactive
  demo, driven by a temporary local tour hook (never committed), through
  launch, #engineering, #design, the Morgan DM, Home, Search, the composer,
  narrow (700 pt) and wide (1600 pt) windows, every Settings pane, the
  Outbox, Saved Messages and Customize Theme. Each window was captured with
  `screencapture -l` in Classic (dark), Vaporwave and Meadow, with the
  theme set through the `-theme` argument domain so no defaults were
  written. Findings V1-V14.
- **Code review.** Six parallel read-only reviews: C transcript and
  conversation window; E Home, Search, collections and panels; F shell,
  menus, onboarding, settings, themes and updates; D composer; B core logic
  and store; A session, sync and protocol (which also read the pinned Raven
  source at `9b01029a`, no live server). Every finding cites code; the ones
  picked for implementation were re-checked before building. Each review
  also re-checked the earlier entries in its area (9.7).
- **Severity.** "Important" meant correctness, data loss, security, broken
  behavior or noticeable stutter; everything else was minor. Tags as
  above. Line numbers refer to `94b60cb` unless an entry says `main`.

The open findings are folded into section 1 with their tmp.md ids, for
example "(opus55 E2)"; a review's ideas are "(opus55 C idea 3)" and the
pass's own ideas "(opus55 idea 7.4)". 9.5 lists where each one went.

## 9.1 Pull requests

All open, none merged; the owner merges. At the time of writing (19:15
CET) every PR had reached review steady state. Native CI was green on the
latest commit of #217, #223, #224, #226 and #244; the others were queued
for the one GUI runner (9.6). #229's first run there caught a real bug,
fixed in `2436aa8`, and #221 was refreshed against `main` after a
conflict, so both wait for a new run.

| PR | Finding | Change | Review state |
| --- | --- | --- | --- |
| [#217](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/217) | C1: opening another conversation kept the old caret | A new conversation no longer inherits the old caret, so Message commands cannot target an unseen message | Steady state; native CI green |
| [#221](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/221) | C2: #169's System and thread gates were unreachable for six commands; the hover bar offered React, Reply and Reply in Thread on System rows | Message commands and the hover bar stay off System rows; thread commands are off inside threads | Steady state; refreshed against `main`, native CI pending |
| [#223](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/223) | A1: notifications for conversations the reader never joined, and for DM edits | Notifications only for channels the reader is a member of, DMs, or mentions; DM edits do not notify | Steady state; CI green |
| [#224](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/224) | A5: with retention off, a re-acknowledged send duplicated a row and the next load crashed | The retention-off history merge no longer crashes on duplicate rows | Steady state; CI green |
| [#226](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/226) | A6: a broken or oversized image was downloaded again on every render and scroll | Thumbnail download failures are remembered (bounded memo, retry window) | Steady state; native CI green |
| [#229](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/229) | B2: one undecodable send or draft row stopped every send, read receipt and staging cleanup | One undecodable outbox row no longer blocks every send; the Outbox says when rows could not be read | Steady state |
| [#231](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/231) | E1: collection windows kept the selection by row index | Collection windows keep the selection on the same record across reloads | Steady state |
| [#232](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/232) | F1: an unreadable `accounts.json` was overwritten by the next sign-in | An unreadable `accounts.json` is set aside and never overwritten | Steady state |
| [#234](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/234) | V1: the toolbar title was drawn over transcript text | An explicit blur edge under the toolbar (`TranscriptTopEdge`) | Steady state |
| [#239](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/239) | F4: the Compact checkbox went stale and the text-size slider turned compact mode off | Settings ▸ Reading: the compact checkbox and the text size slider each write only their own key | Steady state |
| [#240](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/240) | tmp.md §10: test runs left preference files behind | Update checks use an in-memory preference store; no more leftover plists | Steady state |
| [#241](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/241) | C3: "Copy Link" on a link copied the message permalink; the URL could not be copied or opened | Right-click on a link offers Open Link and Copy Link (or Copy Email Address); the message item is "Copy Message Link"; a right-click outside the selection moves the caret | Steady state |
| [#242](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/242) | B1: tried, parked or refused sends could never be discarded and held the staging budget | The Outbox can discard sends that were tried, parked for review or refused, and frees their staged files | Steady state |
| [#243](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/243) | V13: thread roots carried no marker in the transcript | A "View Thread" pill under thread roots opens the thread | Steady state |
| [#244](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/244) | None: `main`'s Release build is broken | `swift build -c release` fails on `main` since 56e5e54 (#233), because `RichTextCodec.parseCount` is DEBUG-only and a self-check uses it unconditionally; the check now compiles in DEBUG only and prints SKIP in Release | Steady state; native CI green |

Merge notes:

- Merge #244 first: until it lands, `main` does not build in Release.
- #221 overlaps #237 (2.5.1), which also hides the hover buttons on System
  rows and lets `validateMenuItem` own message-command availability.
  Merge one and rebase or close the other.
- C5 (a stale hover bar is not re-placed while the pointer stays on the
  same message) overlaps #212, which merged as `8f3d173` after this pass
  began. #212 follows the message from the content view's layout
  callback; a render-only reflow probably still leaves the bar, so C5 is
  merged into 2.5.3's hover-bar entry.

## 9.2 Findings behind the pull requests

Kept here so the detail survives; the backlog does not repeat them.

- **C1 (#217)** `[V]`. `select(_:anchor:record:)`
  (ConversationWindow.swift:1052-1092) cleared `highlightRect` and
  `caretMessageLocation` (:1082) but not the text view's selection,
  `messageRanges` or `messages`; `leaveConversation` (:1123) and `use`
  (:916) do call `clearText()`. The first render captured the caret
  against the previous conversation's `messageRanges` (:1208-1221); that
  ID is absent from the new ranges, so #145's "message is gone" fallback
  placed the caret on the new conversation's message nearest the old raw
  offset (:1438-1444), and a text selection was restored verbatim
  (:1445-1446). The highlight is re-derived only when it is non-nil
  (:1452), so the target was invisible. `selectedMessage` (:2081) and menu
  validation then enabled Reply ⌘R, Reply in Thread ⇧⌘T, React, Pin, Save,
  Remind, Forward, Copy Message Text and Who Has Read, plus the VoiceOver
  actions and Space Quick Look, all aimed at an arbitrary message; before
  the first render `selectedMessage` still resolved to the previous
  conversation's row. Scenario: in A, click a hover-bar button or a file
  card (both set the caret), switch to B and press ⇧⌘T: Nevermore sends
  `create_thread` for an arbitrary mid-history message in B. Proposed fix:
  restore the caret only when the old ranges belong to `channel.id`,
  otherwise place it at (0,0), and make `selectedMessage` nil while the
  ranges belong to another channel. Check: a placement self-check puts the
  caret in a message, calls `select(other)`, awaits the render and asserts
  `selectedMessage == nil` and that `reply:` validates false; repeated
  with a selection, and before the render.
- **C2 (#221)** `[V]`. `validateMenuItem` returned `validateShellCommand`
  first (ConversationWindow.swift:2496-2497), which answers openThread,
  openThreadWindow, react, saveForLater, pin, remind and forward with
  `writable && selectedMessage != nil` (ConversationShell.swift:1366-1369),
  so #169's gate (:2526-2534) only ever saw `reply`. The edit and delete
  rules (:2523-2524) were shadowed the same way (:1370-1371), so Edit
  Message stayed enabled during an edit. `updateHover`/`placeHoverBar`
  (ConversationShell.swift:1106-1146) placed the bar over System rows, and
  `reply` (:2082), `openThread` (:2101) and `canReact`
  (EmojiActions.swift:54-87) had no System check. Scenario: with the caret
  on "Morgan Lee created engineering", ⇧⌘T calls `create_thread` on a
  System message, and hover plus React reacts to it; inside a thread, Open
  Thread in New Window is enabled and does nothing. Proposed fix: one
  predicate shared by `validateShellCommand`, `validateMenuItem`, the
  action methods and `placeHoverBar`; System rows show only More. Check:
  caret on the layout fixture's System row; every selector validates false
  and the hover bar shows no React or Reply.
- **C3 (#241)** `[V]`. `TranscriptView.menu(for:)`
  (ConversationWindow.swift:554-564) returned the message menu whenever a
  message was under the pointer, so super's menu (Look Up, Translate,
  Services) appeared only over dividers, and `messageContextMenu` titled
  `copyMessageLink` "Copy Link" (ConversationShell.swift:1219) while the
  main menu says "Copy Message Link" (MainMenu.swift:216). A right-click
  on a link therefore offered "Copy Link", which copied the message
  permalink (wrong clipboard content from a common command), and the URL
  itself could not be copied or opened. Proposed check: a fixture with
  `<a href="https://example.com/x">`, a synthesized right-mouse-down at the
  link, `menu(for:)`, then the link items carry that URL and "Copy Message
  Link" is present. Follow-ups: 1.2 (blank-space right-click) and 1.6
  (Share, Look Up, Translate, Services).
- **A1 (#223)** `[V]` client trace, server side from the pinned source
  (section 5). `event()` queued any `raven:unread_channel_count_updated`
  `channel_id` (Session.swift:583-586); `ChannelPolicy.shouldNotify`
  (ChannelPolicy.swift:54-65) passed rows with null `muted` and
  `allow_notifications` and never checked `member_id`, and
  `deliverNotification` posted (Session.swift:1371-1391). The unit test
  pinned the bug: its "plain channel notifies" fixture is a `type: Public`
  row with no `member_id` (ChannelPolicyTests.swift:7, :66). The filter
  excluded only `message_deleted`, so the DM edit teaser
  (`message_edited`, `sent_by` = the editor) queued a delivery too.
  Scenario: a colleague posts in #random, which the reader never joined:
  a banner for every message; a DM peer edits an already-read message and
  it is notified as new. Proposed fix: require a non-empty `member_id` on
  the gate row (DM rows always have one); accept unread-count events only
  for `new_message` or an absent type; keep `raven_mention` able to notify
  by recording the trigger kind. Check: `ChannelPolicyTests` (a member
  fixture notifies, a non-member Public row does not) plus an `event()`
  self-check for `message_edited` and a non-member channel. A2 (1.3) is
  the reconciliation half, still open.
- **A5 (#224)** `[V]` client, `[H]` the server returning the existing row
  for a retried `client_id`. With `!retainHistory`, flush appended
  acknowledged rows without deduplicating (Session.swift:975 text, :956
  GIFs), and `load()` builds `Dictionary(uniqueKeysWithValues:)` from
  `memoryMessages` (:665), which traps on duplicate keys in release builds
  too; each pass runs the loads before `flush()` (:609-613). Scenario:
  retention off; a send reaches the server but its response is lost; on
  reconnect the pass loads the conversation (now containing M); flush
  retries with the same `client_id`, gets M back and appends it again; the
  next `load` of that conversation crashes the app. Proposed fix: merge
  acknowledged rows by ID with `load`'s ordering rule, and use
  `Dictionary(_:uniquingKeysWith:)` at :665 as a defence. Check: a
  history-cache self-check. This reverses a section 4 rejection.
- **A6 (#226)** `[V]`. `loadThumbnail` recorded nothing on a 404, a
  transport error, a decode failure or the size guards (over 32 MB,
  20,000 px or 40 MP) (Session.swift:1126-1160), and it runs for every
  visible Image row on each `seenVisible()`
  (ConversationWindow.swift:1553), that is on every scroll move and
  render. Link previews
  (`failedImages`) and GIFs (`inlineImageFailures`) had retry memos;
  thumbnails did not. Scenario: a 48 MP phone photo (about 10 MB) is
  downloaded, rejected by the 40 MP guard, and downloaded again on the
  next frame, two at a time, while on screen. Proposed fix:
  `thumbnailFailures[id]` with the 300 s retry delay for transient errors
  and "until the file path changes" for permanent ones, cleared with the
  other caches on revocation. The optional ImageIO subsampling is in 1.6.
- **B1 (#242)** `[V]`. Apart from acknowledgement, the only path to a
  terminal state was `AccountStore.takeBack` (Store.swift:418-427,
  442-465), gated on `InkRules.canTakeBack` (`attempts == 0 && state ∈
  {queued, retryable}`, InkPlan.swift:82-88); the Outbox's Cancel used the
  same gate (OutboxWindow.swift:194, 284-296), and its other actions were
  Copy and Retry. So every `needsReview` send (the 24-hour rule or a
  revoked target, Session.swift:914-915), every `rejected` send (a
  permanent failure after `beginAttempt`, :922, 976-985) and every tried
  retryable send stayed non-terminal forever. `pruneStaging` protects
  every non-terminal send's attachments (Store.swift:534), `stage` counts
  every staging row against the 256 MiB budget (:743-750), and the
  transcript draws such sends as blocked ink at the end of the
  conversation permanently (ConversationWindow.swift:1198;
  InkPlan.swift:65-71). NEVERMORE-PLAN.md:390 ("Discard/Recover Text
  afterward") and PRIVACY.md:5 ("retained … until sent or explicitly
  discarded") promise a discard that did not exist, and a taken-back send
  kept its staged copy until some later acknowledgement. Scenario: attach
  a file above the site's upload limit (usually below Nevermore's 64 MiB
  allowance); the upload gets a 4xx, the send becomes `.rejected` with one
  attempt, and Cancel is disabled. After a few of these every new
  attachment fails with "Only N bytes remain for staged attachments;
  remove attachments before staging more", and there is nothing to
  remove. Simpler: queue offline, come back after 24 hours, and the
  needsReview send can only ever be sent. Proposed fix:
  `AccountStore.discard(id:)` moves {needsReview, rejected, retryable}
  rows (never uploading or sending) to `cancelled` in one write;
  `pruneStaging(discarding:)` runs after it and after every `takeBack`;
  Discard… appears in the Outbox (keeping Copy) wherever `canTakeBack` is
  false, and on the transcript's blocked send (1.5). Check: `StoreTests`
  stage, accept, `beginAttempt` and set `.rejected`; `takeBack` returns
  nil, `discard` succeeds, the file is gone, a budget-sized `stage`
  succeeds, and `discard` refuses `uploading`.
- **B2 (#229)** `[V]` mechanism, `[P]` frequency (a newer build's
  `SendState` read after a downgrade, or corruption). Follow-up to #185,
  which made recovery and the v3 migration skip bad rows
  (Store.swift:265-283, 557-579) but left them in the table.
  `operations()` decodes with `try` (:362-363), and `flush()` starts with
  `try await store.operations()` (Session.swift:909), so no send leaves,
  the visits loop (:989-1016) never runs, and the account raises attention
  on every pass. The Outbox showed only the error
  (OutboxWindow.swift:147-152), and the bad row's conversation could not
  render (ConversationWindow.swift:1198 → :1475-1478). `pruneStaging`
  decodes every draft and send with `try` (Store.swift:532-533); its
  callers swallow the error, so staging was never reclaimed and B1's
  budget error followed. The #185 tests asserted that `operations()`
  "rightly refuses" the corrupt row (StoreTests.swift:424, 454). Proposed
  fix: decode per row (`compactMap` plus a log warning) in `operations()`
  and `pruneStaging`; expose `undecodableOperationIDs()` so the Outbox can
  say "1 send this version cannot read" and offer a Discard by id; in
  `pruneStaging`, protect staging ids found textually in undecodable
  payloads; give the visits loop its own `do/catch`. Follow-up in 1.2.
- **E1 (#231)** `[V]`. Every reload called `table.reloadData()` without
  capturing or restoring the selection: `apply(rows:)` for refresh and
  Load More (CollectionWindow.swift:357-368), `restrictRevoked()`
  (:369-374), which runs on every `sessionChanged` for every collection
  window (ConversationWindow.swift:833), and `applySearch()` while typing
  a filter (:262). Only `clearFilter` restored by `name` (:227-261), and
  its comment says the selection otherwise "follows the moving indices";
  `selected` is `records[table.selectedRow]` (:398). Scenario: Threads
  window, thread X at row 4; ⌘2 again refreshes the window
  (ConversationActions.swift:71); a reply elsewhere moved thread Y to the
  top, so row 4 holds another thread and Return opens it; in the Inbox,
  new notifications shift the rows and Mark Selected Read marks other
  items. Proposed fix: one capture-and-restore-by-`name` helper around
  every reload (reuse `restoreSelection(matching:)`), deselecting when the
  record is gone. Check: select `b` in [a,b,c], `apply(rows:[n,a,b,c],
  refresh:true)`, and assert `selected["name"] == "b"`; repeat for a
  narrowing filter and a revocation above the row. This also answers the
  #84 note in Appendix A. The `restrictRevoked` early return is in 1.3.
- **F1 (#232)** `[V]`, data loss. App.swift:146-166 decoded
  `accounts.json` (:156) inside the launch `do`; any throw (a decode
  error, an unreadable file, a failed permission tightening at :147-150)
  went to `catch { showError(error); newWindow(nil) }` and left
  `accountRecords == []`. `add()` then found no previous record (:269),
  created a new UUID (:270), and `persistAccounts()` (:257-259) atomically
  rewrote the registry with only that account (:276-277), orphaning every
  old account directory and Keychain item for good, the durable outbox
  included. Proposed fix: a Core `AccountRegistry` that, on a read or
  decode failure, moves the file aside (`accounts.unreadable-<date>.json`),
  says the data is kept and refuses to overwrite until acknowledged.
  Check: NevermoreCoreTests report corrupt bytes as unreadable, keep the
  original bytes at the backup path, and throw on a save without
  acknowledgement. Re-attaching orphaned directories is in 1.2.
- **V1 (#234)** `[V]`. In Classic, Vaporwave and Meadow the conversation
  title ("launch / Acme"), the subtitle and the glass toolbar capsules sat
  on legible message text. The investigation is in section 5.
- **F4 (#239)** `[V]`. `compact.state` was read only in `init`
  (Onboarding.swift:237). View ▸ Compact Message Spacing writes the default
  and calls `reloadReadingControls()` (ConversationWindow.swift:2205-2208),
  which refreshed only the slider (Onboarding.swift:491-504). The checkbox
  and the slider shared `changeReading` (:341-346), which wrote
  `compactMessages = compact.state == .on` (:507). Scenario: open Settings
  once, close it, choose View ▸ Compact Message Spacing and reopen Reading:
  the box is unchecked, and moving the slider turns compact mode off in
  every window. Proposed fix: reload `compact.state` in
  `reloadReadingControls()`, and give the two controls separate actions
  that write only their own key.
- **Test preference files (#240)** `[V]`. `UpdateTestPreferences` in
  UpdateMonitorTests opened a `UserDefaults` suite named
  `NevermoreUpdates-<UUID>` per test, and the native `UpdateSelfChecks` one
  named `NevermoreUpdateSelfCheck-<UUID>` per run;
  `removePersistentDomain` empties a domain but leaves its plist. Counts
  and the cleanup command are in 9.6 and section 5.
- **V13 (#243)** `[V]`. The main render never read a message's
  `is_thread` (ConversationWindow.swift, row rendering around
  :1335-1365), so a message that started a thread looked like any other,
  with no reply count and no "View Thread" link; it was reachable only
  through the hover bar or ⇧⌘T, and a reader could not tell a conversation
  was going on in a thread. Raven web shows a thread affordance under every
  thread root. The reply count is a follow-up (1.6) and a hover preview is
  1.8 item 36.

## 9.3 Review declines and deferrals

- #223 declined: tightening `event_type` handling for events other than
  the unread-count event; handling a non-string `member_id`. Refuted: a
  claimed quiet-hours re-queue (there is no re-queue; section 4).
- #224 declined: a 1,500-row cap (section 4 keeps the older window on
  purpose); skipping empty IDs.
- #226 declined: a DEBUG-only download seam, because CI's native
  self-check runs a Release build, so the seam must exist there.
- #229 deferred: `pruneStaging` protects files named in unreadable
  terminal rows (1.2). Deferred from the round after the CI fix: an
  outbox whose rows are all unreadable shows the generic empty state
  (1.5), and the Outbox reload and account removal decode every pending
  payload twice (1.3).
- #221 declined (round after refreshing against `main`): adding
  `vote(_:)` to the System-event check's shared command list. Vote is
  enabled only on Poll messages (`validateMenuItem`, ConversationWindow
  on `main`), so a System event can never enable it, and the same list's
  "a message enables the message commands" assertion would then fail.
- #232 declined: round-2 wording and file-name prefix suggestions.
- #241: the reviewer's fix (build the menu for the link's message) was
  refuted, because message commands read `selectedMessage` when they run,
  so the fix moves the caret instead (section 4). Its suggested
  `copyContextLink` call in a self-check was not used, because that writes
  to the general pasteboard. Deferred from round 3: a right-click in blank
  space drops the selection, and the selection-end boundary is inclusive
  (1.2); the reviewer's `index < NSMaxRange(range)` change alone was
  declined (reason in the 1.2 entry).
- #243 deferred: the reply count on the pill (1.6).
- #244 deferred: an atomic `parseCount` so the re-parse check runs in
  Release (1.9).

## 9.4 Removed from the backlog as done

- 1.2 "The member roster filters during IME marked text": fixed by #139
  (merged `1528a22`; `hasMarkedText()` guards at
  MemberRosterWindow.swift:184, :189 on `main`).
- 1.2 "Retracting an already-gone vote reports completed": fixed by #151
  (merged `e4b6c7f`; `PollError.noVote`, PollWindow.swift:19, :609 on
  `main`).
- 1.3 "Markdown mode measures the whole source per keystroke": fixed by
  #206 (`sourceHeight(upTo:)`, InlineComposer.swift:109 on `main`).
- 1.5 "The Messages rotor falls back to Attachment": fixed by `4935eb4`
  (#191).
- 1.4 "sent link preview titles" in "Surfaces that ignore the theme":
  fixed by #191 (`themeText`, TranscriptMedia.swift:305).
- 1.5 "Inline GIFs have no accessibility description": narrowed to the
  placeholder; stills now say "Image, alt".
- 1.2 "A sustained realtime burst can starve notification delivery":
  reworded, since #129 it delays rather than drops.
- 2.5.4 "compact continuation times" (fixed by #210, merged `fa17e97`) and
  "rotor text for empty-HTML messages" (`4935eb4`).
- Appendix C 15.1 "Reply chosen while editing another message is silently
  dropped": fixed by #187.
- C4's parse half: fixed by #233 (merged `140da03`); the deleted-row
  residual is in 1.2.
- E4's stale Later snapshot: fixed by #214 (merged `6ab0a6c`); the
  per-keystroke rebuild is in 1.3.
- Older entries the status check found fixed that section 1 no longer
  listed: the File panel re-click retry (`d46d96f`,
  ConversationWindow.swift:2418-2420); Search footer provenance (#119,
  per-tab `indexErrors`, `cacheOnly` and `serverHits`); thread fetch
  failures under a cache render (#178); a forced Home refresh dropped while
  one is in flight (#136, `pendingForceRefresh`), which also closes
  "Refresh Home no-ops while in flight"; the chooser's typed-prefix empty
  message (#124); Home's early `loadedAt` stamp (#116); the mention list
  not refreshed on Markdown caret moves (#194,
  InlineComposer.swift:62-68); the staging error naming the global budget
  (#125); `realtimeLive`
  on reauthentication (#186); `presenceUnavailable` latching (#111); the
  unbounded `markUnread` poll (#51, 5 s deadline); `sendGIF` re-entrancy
  (#133); the per-lookup document-cache clear (#110); the `URLSession`
  leak (#117); the ten-channel notification cap (#129, also 2026-11-20
  N5); the `limit: 1` notification read (#155, #196); the
  `deliverNotification` read seam (#196); the token-endpoint
  `server_error` (#175); `seenVisible` and hover lookups (#184). Fixed
  after the review baseline: the failed `get_unread_threads` read (#216),
  `loadCachedLatest` (#225), the HTTP 409 wording (#209), `imageData`
  coalescing (#208) and the memory-only `lastConversation` (#215).
- Merged while this pass was being recorded: #222 (`4c2ef70`) shows
  queued sends only at the live edge, so "pending sends are appended to
  anchor and history windows" left the 1.3 list; #211 (`eb78b6e`) escapes
  the selection in Markdown source formatting (Appendix C 15.2); #220
  (`f992a7a`) refreshes Search rows on presence and resets `selectionKey`;
  #212 (`8f3d173`) re-places the hover bar on view layout (C5 residual in
  2.5.3); #213 (`0354f12`) clears the inline-code background with its
  font.

## 9.5 Where each finding went

- Visual: V1 #234; V2 1.4 (theme editor clipping); V3 1.4 (short
  conversations); V4 1.4; V5 1.4; V6 1.10 NM-16; V7 1.10 NM-07; V8 1.4;
  V9 1.4; V10 1.4 (empty states); V11 1.4; V12 1.4; V13 #243 (follow-up
  1.6); V14 1.4 (surfaces).
- Transcript: C1 #217; C2 #221; C3 #241 (follow-ups 1.2, 1.6); C4 fixed
  by #233, residual 1.2; C5 2.5.3 (hover bar entry, after #212); C6 2.5.3
  (selection by raw offset); C7 1.5; C8 1.2; C9 1.4; C10 1.5. Ideas: 1
  2.5.3 (with C6); 2 1.3; 3, 4 and 5 1.5.
- Home, Search, collections: E1 #231 (early return 1.3); E2 1.2; E3 1.5;
  E4 1.3; E5 1.2; E6 1.2; E7 and E8 1.2 (one entry); E9 1.10 NM-10; E10
  1.5 (Outbox Return); E11 1.4; E12 1.3; smaller items: Scheduled anchor
  1.2, Outbox thread rows 1.2, roster Return 1.5. Ideas: 1 1.6
  (Mac-native list); 2, 3 and 5 1.6; 4 1.5.
- Shell, settings, themes: F1 #232 (remainder 1.2); F2 1.2; F3 1.3; F4
  #239; F5 1.9; F6 1.4; F7 1.2 (with D1); F8, F9 and F10 1.5; F11 1.4.
  Ideas: 1 1.6 (with A idea 1); 2 1.6; 3 1.5; 4 1.6 (notifications); 5
  1.8 item 39.
- Composer: D1 1.2; D2 1.2; D3 1.2; D4 1.2; D5 and D6 1.3 (composer per
  keystroke); D7 1.2; D8 1.2; D9 1.5; D10 1.2; D11 1.2; D12 1.5. Ideas
  1-5 1.6 (composer helpers).
- Core and store: B1 #242 (remainder 1.5); B2 #229 (follow-up 1.2); B3
  1.2; B4 1.2; B5 1.2; B6 1.2 and section 3 question 12. Ideas: 1 1.3
  (store writes); 2 1.3; 3 1.9 (terminal outbox rows); 4 1.6; 5 1.3.
- Session and protocol: A1 #223; A2 1.1 item 2 and 1.3; A3 1.2; A4 1.1
  item 4 and 1.2; A5 #224 (section 4 reversed); A6 #226 (remainder 1.6);
  A7 1.2; A8 1.2. Ideas: 1 1.6 (with F idea 1); 2 1.2; 3 1.3; 4 1.3
  (first entry); 5 1.2 (with A3).
- The pass's own ideas (tmp.md §7): 7.1-7.5 1.8 items 34-38; 7.6 1.7
  sweep 2; 7.7 1.4 (with V4).
- tmp.md §10 test preference files: #240.

## 9.6 Local evidence and CI notes

- **Leftover test preference files.** At the start of the pass the review
  Mac held 2,554 `NevermoreUpdates-*.plist` and 45
  `NevermoreUpdateSelfCheck-*.plist` in `~/Library/Preferences` (2,599,
  the figure in the pass's plan); by the end it held 2,834
  `NevermoreUpdates-*.plist` in `~/Library/Preferences` and 502
  `NevermoreUpdateSelfCheck-*.plist` in the app container, all from test
  runs before #240. (Mid-November the count was 1,096 and 328.) The owner
  can remove them with the command in section 5.
- **Frame autosave keys.** The app's defaults held 78 per-window frame
  autosave keys (F5, 1.9).
- **CI on 2026-12-01.** The native `test` job ran only on runner
  `ec331b05` (v13.0.0, graphical login). Runners `74998ab1` and `99b765fa`
  (v13.2.2) failed in seconds at "Require a graphical login", so jobs
  needed re-runs until they landed on `ec331b05`, about 10 minutes per run
  (the command is in section 5). `main`'s own push runs all ended at that
  step, which is how a Release-only compile error (#244) reached `main`
  unnoticed. Suggestion to the owner: restrict the job to GUI-capable
  runners by label (section 3, question 11). The failing runners' own
  error says the same: remove their `xcode-current` label (CICD.md).
- **What CI caught that local runs missed.** #229's first CI run on the
  GUI runner failed "account removal says 3 unsent messages": a review
  fix had made the count optional, so the removal alert would have read
  "Optional(3) unsent messages" (fixed in `2436aa8`). The full native
  self-check had not been re-run after that review commit. Habit: run the
  whole `--demo --self-check` after every review-fix commit, not only the
  module that changed.
- **Branches refreshed against `main`.** #221 conflicted with `main` after
  #210 rewrote the compact check its System-event checks follow
  (resolved by keeping both). #221, #241, #242 and #243 carry `main` plus
  #244's fix, so their diffs show #244's commit until it lands.
- **Not measured.** No live Raven server, Instruments trace or signed
  Release run came from this pass; B3's quadratic parse and F3's audit
  timing are traced or estimated, not measured.

## 9.7 Status of earlier entries

The six reviews re-checked the older entries in their areas: LIVE, FIXED
or CHANGED. Live entries carry their pointers in section 1; fixed ones are
in 9.4. What remains:

- **Changed, not in section 1:** an evicted `historyUpperID` no longer
  falls back to the newest page when a visible survivor is cached
  (ConversationWindow.swift:1258-1270); Copy Transcript and the code
  reader use the cache from the context menu since #168 (`plainBody` and
  `CodePresentation` still parse, 1.3); pending read watermarks answered
  `false` are no longer replayed, because flush is skipped while
  `readOnly`, the only case where `track_visit` returns False; the
  withdrawn receipt's Session half follows the `track_visit` entry in 1.2.
- **Live in Appendix C:** 15.1 no reply composer in the thread inspector
  (now also 1.6); anchored open never resumes auto-follow; the inspector
  restores its selection by raw offset (ThreadInspector.swift:232-235).
  15.2 all live on `94b60cb`: multiple selections (now also 1.5),
  unescaped source formatting (fixed since by #211), Clear Formatting
  gaps, the `pasteLinkingAddresses` span, missing VoiceOver on/off state,
  the checkpoint before the guard (ComposerTyping.swift:280/284) and the
  table cell items. 15.3 the download lease scope (RavenClient.swift:177-190),
  the global 8 MiB cap, socket events re-dispatched in separate Tasks,
  IPv6 loopback normalisation (`[P]`), the PKCE state compare (negligible),
  unbounded socket payloads and `ReleaseCheck` dropping sha256 and size.
  The v2 FTS backfill is moot (v1 and v2 shipped together), but a future
  FTS schema change must rebuild in its own migration, because #181 never
  re-indexes unchanged rows. 15.4 `restrictRevoked` keeps `deletedIDs`
  rows; scheduled Edit Text is a no-op for attachment-only messages; the
  side column is silent when the parent thread is deleted
  (SearchView.swift:1028-1036). 15.5 restoration purged before account
  removal succeeds. 15.6 `message_deleted` durability (1.2) and `App.add`
  using `windows.last` (section 3, question 8); the `stop()` caches are
  #219 (open).
- **Live on `94b60cb`, implemented by other passes:** Search avatar and
  presence observers (SearchView.swift:120-129) and `reset` keeping
  `selectionKey` (`[H]`), fixed by #220 (merged `f992a7a`);
  `Session.stop()` caches, #219 (open).
- **Live and minor:** the `RecentIdentifiers` doc note (Appendix A, #56).

---

# Appendix A. Pull requests from the reviews

The 2026-12-01 passes' pull requests (#210, #214, #220, #218, #228, #230,
#237, #238) are listed in sections 2.1 and 2.5.1; the implementation
pass's (#209, #216, #225, #233, #235) are in section 7.1; the third
pass's (#211, #222, #227, #236) are in section 8.1; the Opus 5.5 pass's
fourteen (#217 to #244, open at the time of writing) are in section 9.1.
The historical audits are in the table below.

**Follow-up audits on `63194f6`.** The table records implementations for verified findings. Use the linked PRs for current CI and branch status.

| Finding | Implementation and verification |
| --- | --- |
| An exact person could disappear behind 100 matching channels | [#70](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/70) ranks the full directory before limiting the result. A fixture with 101 matching channels moved the exact person from absent to first. In an optimized seven-run probe with 3,000 people and 3,000 channels, median matching time fell from 35.2 to 14.2 ms on the review Mac. These timings exclude AppKit. |
| Invalid reply counts or file sizes could interrupt Home rendering | [#71](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/71) omits invalid metadata while retaining each row. Boundary coverage includes a valid zero, an absent field and a maximum-size integer string. |
| A scheduled message could slip by one slot | [#76](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/76) derives the create and reschedule payloads from the displayed minute. The native picker retained 37 hidden seconds on baseline. The fixed calculation covers midnight, a non-hour site offset, and the spring clock change. |
| A failed File download stayed stuck on the same attachment | [#78](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/78) adds Try Again, same-file retry and explicit Save As retry. An offscreen AppKit probe checked the failure action, and the loopback fixture exercises each entry point. An independent implementation in [#72](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/72) (`audit/0zimz457-file`) verifies duplicate activation shares the successful retry in the same panel. Its native CI passed. Forgejo could not publish an inline suggestion, so a separate GLM review checked the same head and found no actionable issues. |
| The Code Reader could close on an older row still in memory | [#73](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/73) (`audit/0zimz457-reader`) uses one channel-scoped cached lookup. Native checks cover the 1,000-row boundary and actual eviction. The store test covers channel isolation and deletion. One GLM round confirmed the existing history-retention guard and disk-read coverage. |
| Search showed empty results early and shared failure state across tabs | [#74](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/74) (`audit/0zimz457-search`) scopes progress and errors to each tab. The loopback fixture holds Search with no local matches and fails Files independently of Messages. One GLM round checked task cancellation and fixture bounds. |
| Unread and linked-document text stayed small at large reading sizes | [#75](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/75) (`audit/0zimz457-type`) scales both runs. The native transcript checks 11, 13, and 24 pt, the unread divider's copy attribute, and a document type without an identifier. The first GLM round improved coverage and partial-link copy. The second raised minor test and organization suggestions. |
| Mention candidates were rebuilt on every keystroke and caret move | [#98](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/98) gates pool construction on `MentionCompletion.query` and caches the pool behind new `AccountSession` version counters (`directoryVersion`, `channelsVersion`, `generation`, revoked-channel count). A self-check counts pool builds while typing. Branch `feat/mention-pool-gating`. Merged into main after a CI fix (self-check cache reset). |
| "Mark All Notifications Read" looked enabled in conversation windows but did nothing | [#99](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/99) adds a session-wide `AppDelegate.markAllNotificationsRead`, retargets the Message menu item to it, and validates both read items in every window kind (`CollectionWindow.markSelectedRead` stays Inbox-only). Branch `fix/mark-all-read-from-any-window`. Merged into main. |
| The composer link-preview card could neither be opened nor dismissed | [#102](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/102) makes the card open its URL (scheme-checked, VoiceOver custom action) and adds a dismiss button tracked per target URL in `ComposerLinkPreview.dismissedTarget`. Branch `feat/link-preview-open-dismiss`. Merged into main. |
| Code-block line counts were off by one on a trailing newline | [#104](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/104) ignores a single trailing newline in `RichCodeBlock.lineCount`; `CodeBlocksTests` updated (4 to 3) plus a new regression case. Branch `fix/code-block-line-count`. Merged into main. |
| The open-conversation chooser listed the account user as a person, leading to a self-DM attempt | [#105](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/105) excludes `session.account.user` from person candidates when no filter is set; asserted in `NativeShellSelfChecks`. Branch `fix/chooser-excludes-self`. Merged into main. |
| Closing a window with several collection windows could orphan some | [#107](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/107) iterates `Array(collectionWindows)` in both close paths, because `CollectionWindow.windowWillClose` removes itself from the owner's array mid-iteration. Branch `fix/collection-windows-iteration`. Merged into main. |
| A refreshed or re-ingested link preview kept its stale LRU position and could be evicted first | [#108](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/108) moves the key to the end of `insertionOrder` on every `store`. Branch `fix/sent-link-previews-lru-refresh`. Merged into main. |
| "Schedule Message" accepted a marker-only draft | [#109](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/109) validates the built draft with `ConversationWindow.hasText`, like `send`, instead of only checking `activeComposer.string.isEmpty`. Branch `fix/schedule-requires-text`. Merged into main. |

The table preserves the original review rounds and validation results at the time of the audits. All 28 changes are in main by `63194f6`. The subsequent File inspector work is also on that revision. Use the remaining findings below when choosing work. Historical branch states in the table describe the original audit date.

**Swift audit follow-up on `63194f6`.** A second pass over the same
revision, concentrating on the update monitor, protocol errors, sidebar
layout, composer accessibility and theme delight. Its PRs are open; the
entries they implement stay in the sections below until they merge.

| Finding | Implementation and verification |
| --- | --- |
| A manual update check could be swallowed by a cancelled request after stop/start | [#87](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/87) drops the cancelled request in `stop()`, lets only the current request tear down the checking state, and clears `isChecking`/`manuallyRequested`. A `UpdateMonitorTests` case holds the first request, stops and starts, and asserts a second fetch; it fails on the base. |
| `.resourceLimit` always said 64 MB per attachment | [#91](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/91) carries the enforced budget, formats it with `ByteCountFormatStyle`, adds one `maximumAttachmentBytes` constant, and pins the channel-ancestry depth guard to `invalidResponse`. |
| `ChannelPolicy.isArchived` failed open on cyclic ancestry | [#92](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/92) fails closed on a cyclic or over-deep walk and documents that an unknown parent stays sendable because the server is authoritative. |
| The hidden muted bell reserved title width | [#94](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/94) collapses the bell with a zero-width constraint, pins the visible bell at `.defaultHigh`, and self-checks both states. |
| The attachment chip hid its Remove control from VoiceOver | [#101](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/101) leaves the chip out of the accessibility tree; a Home self-check asserts the Remove button keeps its label. |
| Rapid theme switching stacked celebration overlays | [#103](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/103) removes an in-flight overlay before adding the next; a theme self-check asserts one overlay. |

**Epic-chicken review on `63194f6`.** Four small fixes, each with regression coverage and native or unit checks. Two overlap concurrent work: [#82](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/82) and #84 both clear a collection filter on Escape, and [#80](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/80) and #92 both make cyclic ancestry fail closed. #80 walks acyclic chains to their end instead of treating depth past eight as corruption, which is the difference to reconcile if both land.

| Finding | Implementation and verification |
| --- | --- |
| A file caption repeated an encoded file name | [#77](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/77) decodes the caption only for the echo comparison; display stays exactly as the index wrote it. `SearchResultsTests` covers the encoded echo, an empty highlight set after dedupe, a malformed `%` caption and highlight remapping past an escape. Three GLM rounds; the last two found nothing actionable. |
| Inserting above a table header duplicated it | [#79](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/79) emits body cells for any inserted row, so multi-row headers and header-only tables are not extended either. Tests pin the top-inserted row's `<thead>` placement (a documented tradeoff), exact removal, and insertion below the header. Five GLM rounds; the recurring placement finding was declined with evidence: native header styling reads the cell tag, the codec round-trips an all-`td` row inside `<thead>`, and the table sheet only inserts below the selection. |
| Cyclic ancestry failed open for archives | [#80](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/80) fails closed on cycles and walks acyclic chains to their end; an ancestor missing from both maps ends the walk as open, leaving the verdict to the server. Tests cover a self-parent, a two-node cycle, a 20-link chain, a far archived or revoked ancestor, and an O(1) channel lookup. Five GLM rounds; the depth-bound major was resolved by removing the arbitrary cutoff, and the last round found nothing actionable. |
| Escape in a collection filter closed the window | [#82](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/82) clears a populated filter first, from the field delegate and from results focus, and closes only when the control and its live field editor are empty. Six native assertions cover both paths and the editor-only case; the full `--demo --self-check` passes 1,328 checks with zero failures. Six GLM rounds; the stale-buffer finding was fixed, and the later repeated suggestions (install a real field editor, add a redundant marked-text guard, rename `onClose`) were declined with reasons recorded on the PR. |

**Third-pass review on `18e8722`.** Five small fixes, each with a build and
a native or unit check; all five are merged. The collection-filter Escape
was also implemented here and closed as a duplicate of #82/#84.

| Finding | Implementation and verification |
| --- | --- |
| A deleted row dropped every parsed document | [#110](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/110) removes the per-lookup whole-cache clear; the deletion and revocation sets already invalidate when they change. Build and demo self-check pass. No parse-count seam exists for a regression test. |
| A presence refusal latched for the session | [#111](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/111) clears the flag on reconnect and retries a refusal once after five minutes, re-arming on failure. Demo self-check passes. |
| Mention ranking folded titles twice per comparison | [#112](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/112) precomputes the folded title and rank, and clears the Release build's only warning. `MentionCompletionTests` covers the rank tiers and an ID tiebreak. |
| The poll deadline picker could walk into the past | [#114](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/114) sets and refreshes `minDate`; the poll self-check drives the real toggle action and asserts the floor advanced. |
| An empty search cache said "No messages match" while the server searched | [#115](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/115) publishes cached hits only when a tab has them, keeps the tab loading otherwise, and documents `fromCache` as result-set-wide. Demo self-check passes. |

**Epic-chicken second pass on `627a0fb`.** Three small fixes, each with a
build and a unit or protocol check; all three are merged. The Home change
went through four GLM rounds (a cancelled task slot, a newer task's slot,
failed-refresh freshness and a failure backoff were each addressed) and the
URLSession change through three.

| Finding | Implementation and verification |
| --- | --- |
| A cancelled Home refresh looked fresh for 120 s | [#116](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/116) stamps `loadedAt` when a refresh finishes, guards the task slot with a refresh generation, keeps a total failure stale so the next display retries, and adds a 15 s backoff for that case. `swift test`; a dedicated regression test is impractical because the cancellation window is not deterministic. |
| `RavenClient` leaked one `URLSession` per re-login and account removal | [#117](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/117) derives session ownership, invalidates an owned session in `invalidate`, `revoke` and `deinit`, and leaves an injected session alone. `SessionInvalidationTests` observes the real teardown through the session delegate for all four paths. |
| Equal thread timestamps ordered nondeterministically | [#118](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/118) breaks ties by ascending thread id, reads the sort keys once per row, and documents the textual comparison. `threadsIdsBreakEqualTimestampsByName` fails on the base and covers a duplicate id, an empty name and an out-of-scope parent. |

**Epic-chicken follow-up on `d86965c`.** Implementation PRs are left open
for integration. The backlog links each implementation and its verification.

| Finding | Implementation and verification | Review |
| --- | --- | --- |
| Rendering one conversation decoded pending sends from other channels | [#123](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/123) filters in SQLite and preserves Swift channel equality, pending-state exclusion and order. The store regression failed before the fix and passed after it, along with the full local Swift suite. A synthetic 1,000-operation SQLite workload returned 10 matching payloads for one of 100 channels. The query still scans metadata. Frame timing remains open. | Two GLM rounds. Verified collation registration and column/payload consistency. |
| A chooser query with zero matches showed a blank list and an active default action | [#124](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/124) shows scoped empty feedback and enables the default action when a result is selected. Nine native assertions cover empty query results, Return and recovery across the three picker modes. | Two GLM rounds. Prefix-specific empty wording remains in §6.5. |

**Nevermore sweep on `d86965c`.** Six small fixes, each with a targeted
check. The pull requests were open at the time of writing; the verification
record is §13.10.

| Finding | Implementation and verification |
| --- | --- |
| A failed emoji page erased pages already loaded | [#134](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/134) keeps rows and the failed offset so Load More retries that page; a demo fixture and a native self-check drive a 50-row first page whose second page fails. |
| Staging errors named the global budget | [#125](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/125) reports the room that applied, refuses empty stages once the allowance is spent, and pins exact-fit and partial-room boundaries. |
| Roster and chooser filters ran during marked input-method text | [#139](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/139) adds the `hasMarkedText()` guard to both fields and checks the notification sender. |
| A send that never left could not be cancelled | [#143](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/143) derives Cancel Send from `InkRules.canTakeBack` so the outbox and transcript agree; a state-matrix unit test covers attempted and unattempted sends. |
| The search thread cache never evicted | [#144](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/144) caps the cache at 24 entries and drops the stalest by fetch time. |
| The update panel kept Download after dismissal | [#147](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/147) derives Download and Dismiss from one `visibleOffer` predicate. |

A seventh branch (a silent no-op for a missing host-slot count) was closed as
a duplicate of #126, which is already on main.

**Epic-chicken audit pass on `d86965c`.** The PRs are open for integration;
the entries they implement stay in the sections below, marked with their
number, until they merge.

| Finding | Implementation and verification | Review |
| --- | --- | --- |
| A re-render restored the caret by raw character offset, so prepending history could move the Message menu to another message | [#145](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/145) captures the caret's message and offset within it before the ranges are rebuilt, restores strictly inside that message's new range, maps an end-of-text caret to the last message, and collapses to the nearest surviving message when the caret's message is gone. A new placement self-check fails on the base revision and passes after the change; `swift test` and the full demo self-check pass. | Three GLM rounds. Round 3 was minor-only; the end-of-text caret and collapse target were fixed. A non-empty selection still restores by raw offset (recorded below); the confirming round and native checks are queued. |
| Home's Mark All Read counted conversations it could not acknowledge | [#146](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/146) adds `HomeUnreadDigest.actionable`, counts only entries with a readable newest-message timestamp and reports the remainder, with an informational sheet when none can be acknowledged. `HomeDigestTests` covers the no-details, details-without-timestamp and cached-fallback cases; `swift test` passes. | Two GLM rounds, minor only. The empty-actionable copy and the latest-without-timestamp test were fixed; a confirming round and native checks are queued. |
| A Files or Links search kind survived a switch to the local Conversations and People tabs | [#153](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/153) applies `criteria.on(next)` for every tab, so the local tabs search the Messages kind and a saved search stores the right kind. A new search self-check fails on the base revision and passes after the change. | Three GLM rounds. Round 3 was minor-only: the filter-semantics test gap is recorded below; native checks are queued. |

**Concurrent follow-up on `d86965c`, merged as `db515b7`.** Two entries
from the 2026-11-20 list are done; the code is in `main`.

| Finding | Implementation |
| --- | --- |
| `releaseHostSlot` contradicted its own comment (N6) | #126 returns silently when the host count is missing instead of calling `assertionFailure`. |
| `Store.stage` named the global budget (N9) | The same merge throws the applied `limit` at both the size guard and the copy guard. |

**Independent pass on `e9a2041`.** Five small fixes, each with a check
observed failing on the base revision before it passed. The PRs are open for
integration; the entries they implement stay in §3 and §4 until they merge.

| Finding | Implementation and verification | Review |
| --- | --- | --- |
| A transient OAuth `server_error` rejected a queued message | [#175](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/175) classifies the token endpoint's server fault as retryable, like `temporarily_unavailable`. `MutationOutcomeTests` gained transient and client-fault cases; the transient case failed on the base. Protocol suite 91/91. | Open |
| A local search snippet dropped a match past the 400th word | [#176](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/176) normalizes whitespace but searches the whole indexed body, then windows around the first match. `localSnippetFindsAMatchPastTheWordWindow` failed on the base; 40 search tests pass. | Open |
| A withdrawn channel's queued read receipt was retried on every flush | [#177](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/177) deletes withdrawn channels' `visits` with their history. `testWithdrawnChannelsDropTheirQueuedReadReceipts` failed on the base; `NevermoreCoreTests` 406/406. | Open |
| Home kept the previous account's content on an account switch | [#180](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/180) schedules a Home rebuild and starts the new account's feed in `use(_:)`. A new `HomeSelfChecks` case failed on the base and the Home module then passed with zero failures. | Open |
| Re-caching an unchanged page re-parsed and re-indexed every row | [#181](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/181) compares the stored payload in the upsert, skips the FTS rewrite for unchanged rows, skips the trim when nothing changed, and encodes stored JSON with sorted keys so equal content has equal bytes. A new store case pins the FTS rowids across a repeated cache; `NevermoreCoreTests` 406/406. | Open |

**Epic-chicken task pass on `db515b7`.** Four fixes, each with a native
check or a documented fixture procedure. The PRs are open for integration;
the entries they implement stay in the sections below until they merge.

| Finding | Implementation and verification | Review |
| --- | --- | --- |
| A notification click at cold launch is dropped before channels load | [#170](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/170) retains the route while the account or channel is still loading, replays it from the session-change observer, expires it after 60 seconds, honors revocation and stopped sessions, and activates only once a live session is found. Collection self-checks cover retention, replay, a revoked channel and teardown; the first run exposed an observer token that was not retained, now fixed. | Open |
| The thread inspector's root goes stale, its failures hide behind a cached render, and it cannot page back | [#178](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/178) rebuilds the header during render, latches refresh errors behind Retry, and adds Load Earlier with a window that grows by one server page per page-back. A rename assertion and `testMessagesBeforeBoundaryReadsTheOlderPage` cover it; the full native suite passes. | Open |
| Hover and caret lookup scan every message range per pointer move | [#184](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/184) binary-searches layout order for both, shares one band scan between thumbnails and the read receipt, and remembers the newest receipt per channel. Layout self-checks probe the first and bottom visible rows, assert range order, and fail against the linear base. | Open |
| One failed visit aborts the flush and marks the account failed; `realtimeLive` survives a disconnect | [#186](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/186) gives each `track_visit` its own catch and leaves the snapshot pending, and clears `realtimeLive` in `reauthenticate` and `stop`. Build and the native suite pass; the loopback fixture is the remaining procedure. | Open |

**Opus review follow-up on `63194f6`.** One branch per finding, each with
new native or unit checks; for #90, #93 and #106 the new check was seen
failing before the fix. The PRs are open for the owner; the entries they implement stay in the
sections below, marked "Implemented in #N", until they merge. Review
rounds and declined suggestions are in the PR threads and the notes after
the original table.

| Finding | Implementation and verification | Review state |
| --- | --- | --- |
| Save for Later could only add; the transcript never showed saved or pinned state; the menu said "Pin / Unpin" | [#81](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/81) reads `_liked_by` (every `get_messages` row) and `pinned_messages_string` (every channel), draws bookmark and pin marks after the header time, and makes the items "Save for Later" / "Remove from Saved" and "Pin Message" / "Unpin Message" (`save_message` with `add: false` removes). `MessageMarkSelfChecks`, `MessageMarksTests`. | 1 GLM round, minor only; CI green |
| No way to copy a whole message; Open Code Reader validation parsed HTML with SwiftSoup on every menu validation | [#83](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/83) adds Message ▸ Copy Message Text and context "Copy Text" (plain text, spoilers masked, shared with Copy Transcript) and validates the Code Reader item through the cached `messageDocument(for:)`. Check against #73, which also touches Code Reader lookups. | 1 round, minor only; CI green |
| Escape in a collection's filter closed the window | [#84](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/84) clears the filter first and keeps the selected record; Escape on an empty field closes. A parallel commit on another branch ("Clear a collection filter on the first Escape") does the same; merge only one. | 1 round; a "major" refuted (PR comment); CI green |
| Annotation lines ignored the reading font and size; "Code · 1 lines" | [#85](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/85) adds `TranscriptStyle.secondaryFont` (system, max(11, size − 2)) for the linked-document line, the fallback note, the Reactions line and the unread and day dividers, and says "1 line". Overlaps #75 on the linked-document and unread lines; merge one and rebase the other. | 1 round, minor only; CI green |
| "11 more than the week before" after an empty week; "You Talk with Most"; "1 queued sends" | [#86](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/86): "None the week before", "People You Talk With Most" (PRIVACY.md too), "N unsent messages" with a singular. | 2 rounds, minor only |
| Notifications always said "New activity in Raven" | [#88](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/88) adds Settings ▸ Notifications ▸ Show: nothing about the message (default, unchanged), sender and conversation, or the message with spoilers masked (240-character excerpt). A conversation not yet in the list stays generic. `NotificationPreviewTests`, PRIVACY.md. | 2 rounds; the re-raised "major" refuted with Raven source (PR comment) |
| Right-clicking Home, a sidebar heading or empty sidebar space showed an empty menu | [#89](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/89): Home offers Customize Home…; headings and blank space offer New Message…, New Channel… and Show Archived Conversations. | 1 round, minor only |
| `www.example.com` did not auto-link | [#90](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/90) links "www." hosts with at least three labels and a letters-only top-level label, opening `https://`; lookalikes stay text; a "www." address carrying a redirect target links too. | 2 rounds, minor only |
| A conversation whose access returned never rejoined its realtime room; a malformed presence reply cleared every presence dot | [#93](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/93) calls `updateRooms()` from `revokedChannels.didSet` and keeps the last presence set unless the reply is an array of strings. The restore check failed before the fix. | 1 round; a "major" refuted (PR comment) |
| Long scrolls lose track of the day (delight) | [#95](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/95) floats the topmost message's day under the toolbar while the reader scrolls, in the day divider's style, fading 1.2 s after scrolling stops; it gives way to a divider at the top and to the earlier-messages spinner. | 1 round; "major" about `NSApp.currentEvent` declined, see notes |
| No Previous Unread Conversation | [#96](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/96) adds Go ▸ Previous Unread Conversation (⇧⌥⌘↑), wrapping like Next Unread. First checks for the adjacent-conversation commands. | 1 round, minor only |
| Each scroll event measured every message twice (3.9 ms p50 for 500 messages on an M4 Max) | [#97](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/97) binary-searches `messageRanges` for the band (0.11 ms p50, same messages in all 50 probe bands). `markSeen` per event remains (§4.2). | 2 rounds; a "major" refuted (PR comment) |
| A conversation with an unsent draft looked like any other in the sidebar | [#100](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/100) shows a pencil in the muted-bell slot (", draft" for VoiceOver), not for the conversation on screen; the session keeps the set from the store and from saves. | 2 rounds; a "major" refuted, two minor fixes applied |
| Escape during IME composition cancelled the reply instead of the conversion | [#106](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/106) lets Escape reach the input method while text is marked, as Return already did. The check failed before the fix. | 1 round; a "major" refuted (PR comment) |

Verification for all fourteen: `swift test` and the full `--demo
--self-check` on each branch (1,321 to 1,334 checks) with only the
focus-dependent flakes listed in §14 failing, rerun where a new name
appeared. CI results are on each PR.

<details>
<summary>Original 28 implementation PRs and review rounds</summary>

| PR | Finding | Branch | What it does | State (2026-11-18) |
| --- | --- | --- | --- | --- |
| [#37](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/37) | Related navigation | `fix/reuse-conversation-windows` | Notification clicks and Inbox, Threads and Saved opens reuse a window that shows the conversation, else a free window of the account; a new window only when none is free. Option-click in collections still opens a new one. | 2 rounds; round 2 re-raised a refuted claim (PR comment); steady; CI green |
| [#38](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/38) | NM-10 | `fix/keep-unread-on-failed-refresh` | A failed unread-count or notification-ID read keeps the last known values instead of clearing every badge, raven and the Dock dot. | 1 round, minor only; steady; CI green |
| [#39](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/39) | NM-08, partial | `perf/presence-without-rerender` | Presence pings post `sessionPresenceChanged` and refresh only sidebar rows and Home, instead of re-rendering every transcript. | 2 rounds; the last claim refuted (PR comment); steady; CI green |
| [#40](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/40) | Related navigation | `feat/clickable-reply-quotes` | Clicking a reply quote goes to the answered message (in place or loaded with context); unloaded quotes name their author from `replied_message_details`; VoiceOver action "Show Answered Message". | 1 round, minor only; steady; CI green |
| [#41](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/41) | NM-04 | `review/badge-contrast` | Make themed Home unread counts legible: the Favorites badge picks a black or white number for its actual fill. | Walkthrough review; CI green |
| [#42](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/42) | NM-H1 | `review/home-state` | Keep Later accurate when a local read fails: each local source on Home carries a loading, success or failure state. | Walkthrough review; CI green |
| [#43](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/43) | NM-05 | `review/home-order` | Make Home module order editable without dragging: Move Up/Down buttons and Option-Up/Down in Customize Home. | Walkthrough review; CI green |
| [#44](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/44) | Related input | `fix/chip-press-defers-render` | Reaction-chip presses run under `LiveResizeTextView.trackPress`, so renders wait for the press like link presses do. | 1 round, minor only; steady; CI green |
| [#45](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/45) | NM-H2 | `review/home-drafts` | Open the intended draft from Later: choose which draft to resume from Home. | Walkthrough review; CI green |
| [#46](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/46) | NM-S2 | `review/compact-preview` | Preview surrounding messages in a compact Search pane. | Walkthrough review; CI green |
| [#47](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/47) | Related composer | `fix/readable-markdown-source` | Switching to Markdown no longer escapes every punctuation mark; a readable candidate is verified by round trip, with the old full escaping as fallback. | 2 rounds, minor only; steady. CI red only from the Services-menu clash that #63 fixes (PR comment); rerun once #63 is in |
| [#48](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/48) | Related navigation | `fix/sidebar-keyboard-opens` | Arrow keys in the sidebar open the conversation the selection rests on after 250 ms; Return opens the highlighted one at once. A sidebar reload during the pause keeps the arrowed selection, which is compared by conversation, not row index; opening a conversation, Home or search another way during the pause cancels the pending open. | 3 rounds; round 2's blocker refuted (PR comment) and its minor race fixed; round 3 minor only; steady; CI green |
| [#49](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/49) | NM-S1 | `review/search-local` | Show eligible cached matches before the thread list arrives. | Walkthrough review; CI green |
| [#50](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/50) | NM-12 | `review/members-roster` | Replace the Members alert (200 names at most) with a searchable native roster that can start a direct message. | Walkthrough review; CI green |
| [#51](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/51) | NM-03 | `review/visit-retry` | Keep read receipts retryable after a failed local write. | Walkthrough review; CI green |
| [#52](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/52) | NM-11 | `review/schedule-feedback` | Distinguish "scheduled" from "draft cleanup failed". | Walkthrough review; CI green |
| [#53](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/53) | NM-19 | `review/complete-reminder` | Complete a fired reminder in Later. | Walkthrough review; CI green |
| [#54](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/54) | NM-01 | `review/gif-recovery` | Stop replaying a GIF when the original send outcome is unknown: an uncertain GIF send waits in Needs Review. | Walkthrough review; CI green |
| [#55](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/55) | Related composer | `fix/markdown-mentions` | Mention completion works in Markdown mode (code spans and fences still suppress it); the popover's list no longer steals the editor's focus. | 1 round, minor only, one claim refuted (PR comment); steady; CI green |
| [#56](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/56) | Related notifications | `fix/notification-grouping` | Notifications stack per conversation (`threadIdentifier`); a failed delivery no longer consumes its dedupe entry; dedupe keeps the newest 1,000 instead of resetting. | 1 round; a major claim refuted (PR comment), minor otherwise; steady; CI green |
| [#57](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/57) | NM-13 | `review/channel-details` | Make channel identity and description visible: a Channel Details sheet in Conversation Info. | Walkthrough review; CI green |
| [#58](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/58) | NM-23 | `review/thread-resize` | Keep an open thread recoverable when the window gets narrow. | Walkthrough review; CI green |
| [#59](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/59) | Related transcript | `feat/edited-mark` | Edited messages show a small "(edited)" after their text, as Raven's web client does. | 1 round; a blocker refuted (PR comment), one minor deferred; steady; CI green |
| [#60](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/60) | NM-02 | `review/history-epoch` | Invalidate overlapping loads on conversation access denial. | Walkthrough review; CI green |
| [#61](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/61) | NM-20 | `review/inbox-read-all` | Mark the entire notification inbox read in one action (`mark_all_notifications_read`). | Walkthrough review; CI green |
| [#62](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/62) | NM-25 | `review/onboarding-labels` | Keep sign-in labels visible and explain the site-specific preset. | Walkthrough review; CI green |
| [#63](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/63) | Related native checks | `fix/menu-check-skips-services` | The native self-check's menu-shortcut uniqueness check skips the Services submenu, whose system items (Make New Sticky Note, Open man Page in Terminal) collided with app shortcuts on the CI Mac and failed unrelated PRs. A second fixture shows a real clash between app menus is still caught. | 2 rounds, minor only; steady; CI green |
| [#64](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/64) | NM-07 | `review/search-filters` | Keep every Search filter reachable in a narrow pane. | Walkthrough review; CI green |

</details>

The combined integration is recorded in main at `04f31ec`. The [original integration notes](https://forge.goodvantage.cloud/Goodvantage/Nevermore/src/commit/63194f6d3472a44f22c81e66ea89add2b3a43b11/ANALYSIS.md) preserve the pairwise conflict inventory, fixture requirements and pre-integration checks.

**Remaining scheduling check.** Confirm whether read-only accounts can still open the date picker. The create action guards the POST after date selection. Exercise both menu validation and direct invocation.

Review notes deferred from the code review's PRs (minor, worth a
follow-up), by PR:

- #37: Option-click detection in `CollectionWindow.open()` reads
  `NSApp.currentEvent`, so direct calls from checks depend on whatever
  event is current; pass the modifier flags in instead (CollectionWindow.swift
  around :309). The Open button's accessibility label still says "Open
  selected result" although its default now reveals in place; make it
  "Show selected result" (CollectionWindow.swift:58).
- #38: the kept values have no staleness bound. See NM-10 (§3.6).
- #40: when `replied_message_details` lacks a name, the quote falls back to
  the raw owner ID; resolve it through the users list first
  (ConversationWindow.swift around :1058). Quote hit-testing is only
  self-checked on a single-line quote; add a wrapped multi-line case.
  Clicking a reply quote while editing a message moves focus out of the
  editor when the answered message is loaded, and does nothing when it is
  not (ConversationWindow.swift around :1240). Pick one behavior; at least
  say why nothing happened. `[H]`
- #44: `TranscriptViewportKeeper.trackPress` has no depth count, so a
  nested press would clear `textUnderPress` and fire `pressDidEnd` for the
  outer one (TranscriptViewportKeeper.swift around :189); count nesting
  if a nested press becomes possible. `PressProbe` was widened from
  `private` so `DelightSelfChecks` can share it. `[H]`
- #47: `RavenMarkdown`'s `startsEntity` treats `&#;` and `&#xZZ;` as entity
  references and escapes them. Harmless (round trips hold); tighten to `&#`
  plus a digit or `&#x` plus a hex digit if exact source matters.
- #47: paragraph text that starts with four spaces or a tab would parse
  back as indented code, so the readable form fails its round trip; full
  escaping does not touch whitespace either, so the export falls back to
  the HTML island form (as it did before #47). In readable mode, escape the
  first leading space as `&#32;` or the tab as `&#9;`. First check that
  `RavenMarkdown.document(from:)` keeps leading spaces in paragraph text at
  all; test `"    see this"` and `"\tsee this"`. `[H]`
- #55: the self-check that mentions stay off inside a code span can pass
  because the query was dismissed, not because of the code span
  (SelfCheck.swift around :183); use a fresh, never-dismissed query.
  `MentionPopover` picks Markdown detection by `textView.isRichText`
  (MentionPopover.swift:38); pass the composer's mode instead, so syntax
  highlighting in the source view cannot switch it. `[H]`
- #56: `RecentIdentifiers` evicts oldest-first and a repeated insert does not
  refresh an entry; say so in its doc comment before it gains another caller.
- #59: when "(edited)" takes its own line after block content, its run has
  no paragraph style, so that line uses AppKit's default spacing
  (TranscriptStyle.swift around :122); give it the body paragraph style in
  the `afterLineBreak` case. `[H]`
- #81: the transcript reads pins from `session.channels` with the
  window's channel as fallback, while `isPinned(_:)` returns nil when the
  channel is not listed; one shared lookup would keep mark and menu title
  in step. Marks build a handler-drawn symbol image per message per render;
  cache by symbol and size if marks become common. Confirm the `_liked_by`
  wire shape (JSON array, string-encoded or native) on Frappe 15 and 16.
- #83: `copyFullTranscript` still spells out the revocation check that
  `channelIsRevoked(_:)` now covers (ConversationWindow.swift around :1843).
- #84: filtering as you type dropped the table selection; implemented in
  #231 (open, not merged), which keeps the selection on the same record
  across every reload (opus55 E1, 9.2).
- #95: the pill's center is set on scroll only, so a resize while it shows
  leaves it off-center for up to 1.2 s; a stale `.scrollWheel` in
  `NSApp.currentEvent` can show it briefly after a placement the app made.
  An explicit momentum flag from scroll-wheel phases would remove the
  `currentEvent` read.
- #96: the no-selection path of Previous Unread Conversation (selects the
  last unread) has no check.
- #100: `AccountSession.holdsContent` calls `ConversationWindow.hasText`;
  move that helper into NevermoreCore with the draft model.
- #63: the menu-shortcut uniqueness check scans one submenu level. No
  static shortcut sits deeper today (Edit > Find > Saved Searches is filled
  lazily by its delegate), but a future one would go unchecked. A recursive
  walk that records full item paths ("Edit > Find > Saved Searches > …")
  and still skips the Services subtree would cover it; give the clash
  fixture a nested duplicate.

**Epic-chicken pass on `d86965c` (23 November 2026).** One branch per
finding, each with a PR against main; verification ran locally (`swift test`
plus `--demo --self-check` where noted) and in CI. All twelve merged into
main by `acfe5bb` (the "open" markers below were written before the merges);
the matching entries in the sections below can now be dropped. #127 (staging
budget) and #130 (host-slot no-op) were closed as duplicates of #125 and
#126, which landed on main.

| Finding | Implementation and verification | Review |
| --- | --- | --- |
| `clearHistory()` deleted projections although its contract keeps them (§3.2) | [#131](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/131) drops the `DELETE FROM projections`; `StoreTests` asserts messages are gone and the projection survives. Caller audit: the only callers are retention-off sync and the user-facing clear; account removal deletes the whole account directory. Full suite green. | 1 GLM round; the Major (caller audit) was answered with the audit on the PR. Merged as `7bb2427`. |
| Selection marks and segmented controls ignored the theme accent (§5.2) | [#141](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/141) uses `themeAccent`/`selectedSegmentBezelColor` for the gallery ring and badge, quick-reaction fill, GIF selection border (re-resolved on redraw via a `wantsUpdateLayer` cell view), Visual/Markdown segments, search tabs, and the update notice. | 2 GLM rounds; round 2's Major (`updateLayer` dead without `wantsUpdateLayer`) fixed. |
| A failed emoji-picker page erased the pages already loaded | [#142](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/142) keeps `items` and the failed `nextOffset` on a page failure (reset failures already re-zero the offset); a demo fixture (`demo-page-failure`) and `EmojiSelfChecks` case drive it; local self-check passes. #134 covers the same fix concurrently. | 2 GLM rounds; the round-1 Major (stale offset) was refuted with the reset path that sets `nextOffset = 0` before fetching; round 2 found nothing actionable. |
| Presence parsing treated empty strings as skippable | [#149](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/149) skips only `.null` entries (cache-key expiry race); an empty user ID is malformed and rejects the reply, so an empty set never silently clears every presence dot. `PresenceReadTests` updated. | 2 GLM rounds; round 1's Major (empty string must be malformed) fixed; round 2 caught an accidentally committed `tmp.md`, removed. |
| `deliverNotification` could swallow an incoming message (§3.5 N4) | [#155](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/155) reads a named-constant page (`notificationPageLimit = 5`) and picks via `NotificationPolicy.nextNotification(in:user:seen:notified:)`, which filters delivered and already-seen (`lastSeen`) rows before choosing the newest foreign one; `newestForeign` is order-agnostic (max by `creation`). Unit tests cover masking, nil watermark, ordering. | 2 GLM rounds; both Majors (heuristic ceiling, phantom re-notify) addressed — named constant plus the `lastSeen` bound and filter-before-pick. |
| Line-capped labels clipped mid-glyph | [#156](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/156) sets `lineBreakMode`/`truncatesLastVisibleLine` on the roster, emoji picker, file inspector and thread-inspector labels; the filename truncates middle so the extension stays visible; truncated labels got tooltips with the full text. | 1 GLM round; Minors (middle truncation, tooltips) applied. |
| Retryable outbox rows and hard errors shared one color | [#157](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/157) moves collection status and search footer errors to `themeAlert`, but keeps retryable outbox rows `systemOrange` so will-retry stays distinct from failed. | 1 GLM round; the Major (collapsing warning onto the alert token) fixed by reverting that one line. |
| Thread replies never raised notifications | [#158](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/158) gates a thread on its parent conversation via a pure, tested `ChannelPolicy.shouldNotify(channelID:channels:revoked:threadParents:)` — revocation on the whole ancestry, gate ID walked to the top-most ancestor with a cycle guard. `ChannelPolicyTests` cover revoked/archived/muted/allow_notifications, unknown IDs, threads, nested threads, cycles. | 2 GLM rounds; the Critical (self-revocation) and Major (one-level gate) folded into the extracted helper with table-driven tests. |
| Collection bottom bar overflowed at minimum width | [#160](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/160) hides the two inbox-only buttons below 720 pt in `updateBarVisibility()` (called from `updateChrome()` and `windowDidResize`, writes guarded against redundant `isHidden`); both actions stay in the Message menu. | 2 GLM rounds; Minors (redundant writes, initial state, menu fallback) addressed; the outside-diff Major was answered — both items exist in MainMenu. |
| Thread root re-parsed on every `updateContext()` | [#161](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/161) reads through `session.messageDocument(for:)`, which parses synchronously on a miss and re-parses when the html bytes change. | 1 GLM round; the Major (cache miss degrades) was refuted — `MessageDocumentResult` has no pending state, a miss parses on the spot. |
| One undecodable saved search discarded all of them | [#165](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/165) decodes entry by entry via `JSONSerialization` and skips undecodable entries; an over-limit stored list (written by a newer version) truncates to its first 30 instead of reading as empty. `SearchSelfChecks` seeds the broken entry alone first (non-vacuous) plus an over-limit case; local self-check passes. | 1 GLM round; both Minors applied. |
| Schedule accepted a message while an edit was open | [#166](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/166) adds `editing == nil` to the schedule validator and guard. | 1 GLM round; nothing actionable. |

---

**Deep-model pass (`epic-chicken-mine` worktree, 2026-11-23).** A fresh read
of the whole app plus five bounded LongCat 2.5 audits (transcript/window,
composer, core/protocol, Home/Search/collections, shell/theme/onboarding).
Findings are consolidated in §15; the implementations are these PRs, each on
its own branch off the then-current main, labelled `zai-model:deep`:

| Finding | PR and status |
| --- | --- |
| Missing host-slot count was not a silent no-op | [#126](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/126) merged |
| Conversation chooser's Cancel had no Escape key equivalent | [#128](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/128) merged |
| An 11th conversation in one burst was never queued (count cap) | [#129](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/129) merged |
| Saved Searches had no target in a non-conversation window | [#135](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/135) merged |
| A forced Home refresh could pass an in-flight one | [#136](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/136) merged |
| Notification picked the newest row even when it was the reader's own | [#132](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/132) closed as duplicate of #155, which landed the same fix on main via `NotificationPolicy.nextNotification` |
| `sendGIF` could post the same GIF twice | [#133](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/133) merged — `acceptingChannels` guard now held through delivery |
| Visual composer accepted an unbounded text paste | [#137](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/137) merged — `paste` refuses text above `RichTextCodec.maximumBytes` |
| Menu-driven caret format left the toolbar stale | [#138](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/138) merged — refresh only when `sendAction` was handled |
| Write in Markdown was not a checked toggle | [#140](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/140) merged |
| Home Mark All Read skipped conversations with no reported latest | [#148](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/148) merged — falls back to the newest cached message and reports acted/skipped/unreadable truthfully |
| Empty poll retraction reported success | [#151](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/151) merged — `PollError.noVote` |
| Attachment window showed saved-file actions before saving | [#152](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/152) merged |
| Buffered responses enforced the byte cap before status classification | [#159](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/159) merged — `readBounded` classifies first; oversized 401 refreshes, oversized 403 maps to its status; 6 boundary tests |
| Re-login invalidated the live client before the Keychain save | [#163](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/163) merged — save first |
| "Mark All Notifications Read" could act on an arbitrary account | [#164](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/164) merged — disabled when ambiguous |
| Clear Received History left decoded GIFs and link previews in memory | [#167](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/167) merged |
| Code-reader context menu re-parsed HTML instead of the cache | [#168](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/168) merged |
| "Reply in Thread" inside a thread created a nested thread; actions offered on System events | [#169](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/169) merged — menu, hover bar, validation and AX all gated |
| Home rows built a DateFormatter per row and dropped the year past a week | [#171](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/171) merged — cached per template/time zone/calendar; `d MMM y` |
| People card showed the empty note on a failed load | [#172](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/172) merged |
| Cancelled search attachment read kept a stale status | [#173](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/173) merged |
| Search preview cache cleared entirely at 51 entries | [#174](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/174) merged — real LRU |
| Ordered lists kept stale numbers after leavingBlock / whole-line delete | [#179](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/179) merged — renumber beside the caret |
| Theme taglines still in the Settings gallery tooltip/AX help | [#182](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/182) merged — owner rule restored |
| Member roster refolded every entry per keystroke | [#183](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/183) merged — `MemberRoster.SearchIndex`, equivalence test |
| One undecodable payload aborted store recovery / the v3 migration | [#185](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/185) merged — rows skipped and os.log-logged, tests corrupt a row via GRDB |
| Composer placeholder was not exposed to VoiceOver | [#188](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/188) merged — placeholder surfaced as accessibility value/help |
| `--demo` never activated the app | [#189](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/189) merged — demo branch activates like the shared path |
| Keyboard Shortcuts window was hand-written and drifted from the menus | [#190](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/190) merged — generated from `NSApp.mainMenu`, HIG modifier order, correct function-key glyphs |
| Reply/edit could clobber each other; deleting the edited message orphaned the edit | [#187](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/187) merged — reply/edit/delete all gated on `editing == nil`; draft no longer persisted mid-edit |
| "writeHistory wedge" / "refreshAfterInflight shadowing" | [#162](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/162), [#154](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/154) closed as false positives — see §12 |



---

**bad-eel review on `94b60cb` (2026-12-01).** Five small changes, each with
a build, the full suite and a native or unit check. See section 6 for the
pass record.

| Finding | Implementation and verification |
| --- | --- |
| Concurrent `imageData(for:)` calls for one picture each fetched it | [#208](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/208) merged — one in-flight task per address; `LinkPreviewLoaderTests` adds a concurrent-ask case. |
| Hover bar was not repositioned when a reflow did not scroll | [#212](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/212) the layout callback follows the message while the pointer is inside; a layout self-check reflows the text and asserts the bar intersects its message. |
| Clear Formatting left the inline-code background | [#213](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/213) the shared editing code color is removed with the font; composer self-checks cover the attributes, the round trip and undo. |
| `lastConversation` was memory only, so Dock reopen landed on Home | [#215](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/215) one encoded defaults value, restored only when its account loaded and cleared when it is forgotten; `WindowStateTests` covers the round trip, malformed data and per-account clearing. |
| `Session.stop()` left draft and composer caches alive | [#219](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/219) the caches clear with the rest of the session state; a lifecycle self-check seeds them and asserts they are empty after `stop()`. |

**bad-eel implementation pass on `94b60cb` (2026-12-01).** Five small
changes, each with a build, the full suite and a native or unit check. See
section 7 for the pass record.

| Finding | Implementation and verification |
| --- | --- |
| HTTP 409 was described as "the site is busy right now" | [#209](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/209) merged — 409 keeps its retryable classification and gets its own conflict wording; `AuthTests` asserts both descriptions. |
| A failed `get_unread_threads` cleared every thread unread badge | [#216](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/216) merged — assign the map only on `.loaded`; a Home self-check seeds the counts and forces a failed refresh. |
| `loadCachedLatest` never retried a conversation it found empty | [#225](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/225) merged — record the key only for conversations that produced a message; a Home self-check caches a message and asserts the preview fills. |
| The thread inspector parsed every reply's HTML on each render | [#233](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/233) merged — read through `session.messageDocument(for:)`; a DEBUG parse counter and a viewport self-check assert a re-render parses nothing. |
| The application menu's Account Preferences and Set Status could be dead | [#235](https://forge.goodvantage.cloud/Goodvantage/Nevermore/pulls/235) merged — target the app delegate, forward to the active conversation window, and disable when there is none; a Native Shell self-check pins the wiring. |

---

# Appendix B. Validation record

The walkthrough review's record. The code review's method is in the
introduction; its checks are listed with each entry and in §1.

**Build and host.** Clean detached checkout of commit `5ada162f2b1c`, Apple Development-signed Release 0.1.0 beta 5, macOS 26 deployment target. Ran on arm64 Mac16,9 with 36 GiB and macOS 27.0.1 build 26A434, using Swift 6.4.2. The executable SHA-256 is `ca1f2c1bb48275aed13e32f24a78cfd1edb493e7d54118603c71711b6b68136a`. Build/signature and plist checks passed. The Release compiler reproduced the actor-isolation warning in NM-A1.

**Automated baseline.** `swift test --disable-keychain --triple arm64-apple-macosx26.0` passed 279 XCTest and 425 Swift Testing cases. The three performance-driver unit tests, 32 packaged rich-text checks, and 10 packaged sound checks passed. The isolated sound/settings fixture passed 15 checks.

The baseline signed app passed its demo native self-check. No real Raven user account was connected. Browser SSO, speech quality throughout the app and idle behavior against a live server remain unverified. The repository documents a preset OAuth client ID but supplies no authoritative mapping to a site origin. PR #62 preserves manual IDs and describes the preset as site-specific. Origin-based automatic clearing would require that mapping.

## 13.1 Release measurements

`python3 scripts/check-performance.py --idle-seconds 300` completed, including fixture cleanup. The large channel retained 1,000 of 10,000 messages and displayed 500. The account fixture and the ten loopback send acknowledgements used synthetic data. Native code blocks, tables, formatting, emoji shortcodes and multilingual messages were included. Downloaded media, multiple live accounts, and reference macOS 26 hardware remain unmeasured.

| Metric | Result | Project target |
| --- | ---: | --- |
| Cached launch, p50 / p95, 5 launches | 554.14 / 627.60 ms | <2,000 ms, pass |
| Cached conversation switch, p50 / p95, 20 samples | 60.46 / 105.88 ms | <100 ms, **miss** |
| Queued-send action feedback, p50 / p95, 5 samples | 20.74 / 35.65 ms | <100 ms, pass |
| Durable enqueue transaction, p50 / p95, 20 samples | 0.64 / 1.25 ms | Diagnostic |
| Scroll layout/display step, p50 / p95, 20 samples | 0.108 / 0.205 ms | CPU-side diagnostic |
| Physical footprint, start / end of idle | 86.85 / 79.86 MB | <200 MB settled, pass |
| Resident bytes, start / end of idle | 152.32 / 61.80 MB | Diagnostic |
| Idle CPU, 302.57 seconds | 0.0169% of one core | <0.5%, pass |

After the driver reached its idle sample, the manual demo and Instruments trials ran separately on the same Mac. These results characterize one app process on a shared desktop. The [9 November signed Release run](docs/implementation/performance/2026-11-09-packaged-final.json) on the same Mac model recorded 296 ms p95 launch, 77.57 ms p95 switch, 3.28 ms p95 send feedback, 47.22 MB settled footprint and 0.0069% idle CPU. The two runs use different revisions and desktop conditions. Treat the current switch miss as a lead for a repeatable comparison, with NM-08 as one candidate. An isolated headless Release seed completed in 3,886 ms. Seed time is outside cached launch.

A second Release run with a five-second idle interval measured **94.82 ms p95** cached switch, **508.71 ms p95** cached launch, **18.84 ms p95** queued-send action feedback, and **85.53 MB** settled footprint. Both runs completed all ten loopback sends. The switch p95 straddles the 100 ms target, so more repeated, controlled samples would be needed to attribute a regression.

A third five-second run on the same machine measured 463.87 ms p95 cached launch, 91.51 ms p95 cached switch, 17.65 ms p95 send feedback and 85.28 MB footprint.

With both thread-list responses held for two seconds, the Release search fixture on main first displayed its cached hit just after two seconds. PR #49 displayed it in 24, 65 and 23 ms across three runs. The final signed fixture also checked selection, duplicate suppression and access filtering. These observations describe time to the local result.

PR #60 also measured the cost of finding affected thread IDs after a membership change. An optimized Swift run with 100 withdrawn rooms and 2,000 known threads found the same 1,100 IDs in four comparisons. The per-room traversal took 52.77 to 54.48 ms. The combined traversal took 0.50 to 0.53 ms. This measures the ancestry calculation and excludes database and network work.

## 13.2 Window capture timing

The signed Release app displayed the 500-message large transcript at 1,080 × 760 pt on the M4 Max. A window-scoped ScreenCaptureKit stream requested 60 Hz, excluded the cursor, recorded the display timestamp of each complete changed frame, and retained no images. Each four-second trial sent 240 pixel-scroll events to that window, reversing once per second. The two trials recorded 136 and 130 intervals. The median intervals were 17.52 and 17.55 ms, the 95th percentiles 99.01 and 99.85 ms, and the maxima 100.16 and 100.57 ms. Both had 34 intervals above 25 ms. ScreenCaptureKit can coalesce identical frames. These are observed changes in captured window content, and do not identify which intervals were caused by the renderer, by input at a scroll boundary, or by capture scheduling. Compare against a simple continuously moving control and record visible offset before using these results to attribute stutter. These two attempts covered formatted text and tables.

Three additional four-second captures used the same Release sources, hardware and 500-message fixture, with a temporary driver for repeatable input. The app confirmed three visible six-frame GIFs, 30 typed characters interleaved with ten incoming messages, and live resize between 1,080 and 1,260 pt. The densely scripted resize reached its first quarter before the time budget expired. Only the target window was captured. The p50 / p95 / maximum intervals between changed frames were 17.42 / 49.34 / 84.04 ms for GIFs (191 intervals), 17.35 / 81.12 / 119.77 ms for typing with incoming traffic (167), and 17.31 / 28.48 / 124.79 ms for resize (205). The GIFs intentionally advance every 80 ms and the typing and arrival inputs are intermittent. These runs establish workload-specific baselines. A separate 10 Hz resize script completed its whole sweep and emitted the completion marker. Its 47 captured changes had a 17.70 ms median, 448.77 ms p95 and 898.58 ms maximum. The different input cadence and low count make these numbers unsuitable for comparison with the dense resize trial. A repeated comparison with matched input and an attributed renderer trace is needed before assigning delays to AppKit layout or image decoding.

## 13.3 Interactive walkthrough

- **Onboarding.** The isolated no-account launch showed Add Raven Account with the site field selected. Accessibility exposed both field labels. Visually, prefilled values hide the placeholders, so the app began with two unlabeled fields and an always-prefilled OAuth client ID. PR #62 adds visible field labels and identifies the ID as site-specific. Test a valid unfamiliar origin, a configured origin, and an invalid origin, keeping the lookup link scoped to the entered site. Browser authentication was outside this synthetic pass. The callback-isolation executable passed all three checks.
- **Home and Search.** Home's unread and Later actions were visible at 1,080 pt. Full Keyboard Access reached the unread actions. A keyboard search for `release` returned three grouped results with visible term highlighting. At 658 × 480 pt, grouping and results held, but many filter chips were clipped and the query moved into toolbar overflow. See NM-06 and NM-07.
- **Conversation, composer and thread.** Verified scrolling to earlier engineering messages, grouped authors, code and quoted replies, and a visible Jump to Latest. The synthetic draft `audit draft` survived a trip to Home and back. Exercised Make Text Bigger from the View menu. Opened a seeded thread and confirmed that resizing through 950 pt discards the inspector. See NM-23.
- **Settings and appearance.** Opened General Settings and inspected the native control groups. Compared dark Classic and Nevermore with light Meadow. Nevermore's ornamentation gives the transcript a distinct identity. Meadow's pale glass makes ancillary composer glyphs and placeholder copy harder to distinguish in the observed frame. The visual follow-up is to audit actual composed foreground/background pairs and use a clearer toolbar/placeholder role wherever they fail the app's text or component targets. With Increase Contrast on, the transcript wallpaper disappeared and the toolbar and date rules became clearer. Selected Meadow while Reduce Motion was confirmed on and captured its settled appearance. A complete animation-timing comparison remains open.
- **Assistive technology.** Ran a brief Home VoiceOver traversal with the OS setting confirmed on, and inspected the AX navigation targets. Spoken phrasing, rotor coverage, and a full reading order matrix remain open. Restored VoiceOver, Increase Contrast, Reduce Motion, and Full Keyboard Access to their initial off states.
- **Frame delivery.** Ran two bounded Animation Hitches captures during direct scroll and 1,080 → 840 → 1,080 pt resizing. The application visibly scrolled and the resize operation succeeded. Both recordings reached their time limits, then failed to finalize. Instruments left two large temporary trace files despite the limits. The trace writers exited and both files were removed. These traces did not yield compositor hitch counts. The separate ScreenCaptureKit estimates above report changes visible in the captured window. Use a tool that demonstrably stops its trace writer and bounds file growth before repeating this experiment.

## 13.4 NM-24 · Attachment press checks passed on the exclusive desktop

On 18 November 2026, both attachment-link press checks and the attachment-name click passed in two exclusive-desktop runs of the Apple Development-signed arm64 Release bundle at `5fa6bbbe8c5c7aec7b1e3adc70104beae8dc6fcc`. The host ran macOS 27.0.1 and the app targeted macOS 26. Both runs used synthetic loopback data and the normal bundle identity.

- `python3 scripts/check-native-attachments.py --user-session --polls --reactions --avatars` exited successfully with 1,154 passing lines.
- `python3 scripts/check-native-attachments.py --save-panel --polls --reactions --avatars` exited successfully with 1,156 passing lines. Save As exported the expected bytes and quarantine metadata outside the sandbox. Closing the attachment window canceled the second save sheet.

This closes the baseline reproduction task. The earlier shared-desktop runs did not record the individual probe values, so their precise failure remains unknown. If it recurs, record `tracked`, `rendered`, both edit counts and the retained-link lifetime. PR #44 covers reaction-chip presses separately.

## 13.5 File inspector follow-up verification

A signed Debug build of the File retry change passed all eight new loopback assertions on the shared development Mac, including the count of HTTP requests for each action. The full local run recorded six failures in draft-link previews, Edit-menu Undo and theme persistence. An unchanged Debug baseline showed three composer shortcut failures and reached its time limit after an unexpected demo-mode alert was dismissed. Another Nevermore process was present during that comparison. These runs do not establish the cause of the broader failures.

The packaged Release build reproduced all 12 File-panel failures reported by native CI on the first PR revision. After the retry fix at `51681d5`, the same checks passed locally. The full Release fixture recorded 1,380 passes and zero failures, including an access-revocation check and exact request counts for all three retry actions. The external Save As sheet was skipped in that run. The earlier release timings remain the performance baseline.

## 13.6 Code Reader, Search, typography, and File retry verification

The macOS 26-targeted Swift suite passed with the four patches applied
together. Eleven Python tests for the native fixture driver and packaging
lint also passed. Each primary AppKit regression failed on the baseline
product code and passed after the change. The expanded reading-size
checks passed in the subsequent Release run. The fixtures used synthetic
loopback responses.

A local Debug store probe seeded 1,000 messages in one conversation with
roughly 360 bytes of body text each. Across 20 repetitions after a warmup,
the median for loading the page and finding the target was 27.6 ms.
The exact lookup took 1.04 ms median and returned the same payload each
time. This measures the store path on the test Mac. Frame delivery remains
covered by the measurement proposal in §4.7.

Two local combined runs overlapped another Nevermore process. The Debug
run reported the new regression checks as passing and exposed failures
around transcript presses and Quick Look focus. The later Release run
passed the expanded typography and attachment retry checks, then reached
its 240-second deadline. Verify broad native behavior in the independent
CI runs. For a focused press investigation, reproduce as the sole
Nevermore instance and log the probe values below.

## 13.7 Epic-chicken verification

`swift test --disable-keychain --triple arm64-apple-macosx26.0` passed on
the final head of each PR: 383 tests in 31 suites for #77, 382 for #79, and
381 each for #80 and #82. A Debug build of #82 ran the full
`--demo --self-check`: 1,328 checks passed with zero failures, including six
new collection-Escape assertions, and the suite was rerun after the final
field-editor change with the same result. Each new unit expectation was
observed failing against the unfixed source before it passed. No live Raven
connection, Instruments trace, signed Release run or GUI screenshot came
from this worktree; CI carries those checks.

## 13.8 Epic-chicken second-pass verification

`swift test --disable-keychain --triple arm64-apple-macosx26.0` passed on
the final head of each PR: 383 XCTest in 31 suites plus 80 Swift Testing in
6 suites on `627a0fb`, 84 Swift Testing after #117, and 384 XCTest after
#118. The new expectations were observed failing against the unfixed source
before they passed (the thread tiebreak test and the session-invalidation
suite). All three PRs carry green Native Mac checks and a completed GLM
review on the merged head. No live Raven connection, Instruments trace,
signed Release run or GUI screenshot came from this worktree.

## 13.9 Epic-chicken follow-up verification

Built the macOS 26-targeted debug app with Xcode 27.2. The unpackaged
native suite ran the grouped-reply probe and the nine new chooser
assertions. Its packaged-resource check requires an app bundle, and
focus-dependent press and formatting checks varied across bare runs.
The review used local fixtures. The interactive screen and frame timing
still need a dedicated pass.

## 13.10 Nevermore sweep verification

Baseline `swift test --triple "$(uname -m)-apple-macosx26.0"` passed 406
tests in 34 suites on `d86965c`. A debug `--demo --self-check` run recorded
1,448 PASS and two failures, both the focus-dependent flakes documented in
§14 while another Nevermore instance drove the desktop; no failure was
attributed to the product. Targeted suites passed for each change:
`StoreTests` (25 tests) and `InkPlanTests` (8), and the emoji module passed
its own assertions, including the new paged-failure case that fails without
the fix. No live Raven connection, Instruments trace or GUI screenshot came
from this worktree; Native Mac checks run in CI.

## 13.11 Epic-chicken audit-pass verification

`swift test --triple "$(uname -m)-apple-macosx26.0"` passed 407 tests in 34
suites on the audit-pass branches. Each new AppKit expectation was observed
failing against the unfixed source before it passed: the placement check on
the base revision, the search check with `tabChanged` unchanged, and the
`HomeDigestTests` actionable set before the digest change. A Debug
`build-app.sh` build ran the full `--demo --self-check`; a first run showed
six focus-dependent failures while other agents drove the shared desktop,
and a clean rerun passed with zero failures. No live Raven connection,
signed Release run or GUI screenshot came from this pass; CI carries those.
The bounded LongCat audits of the session, store/Home and transcript shell
independently re-derived the selection-restore defect that #145 fixes, and
added the `visibleAnchor` scan, the rotor fallback and the HomeFeed entries
recorded above.

## 13.12 Independent pass verification

Baseline `swift test --disable-keychain --triple "$(uname -m)-apple-macosx26.0"`
passed 406 tests in 34 suites on `e9a2041`. Each new expectation was observed
failing on the unfixed source before it passed: the transient OAuth code, the
long-message snippet, the withdrawn receipt, Home's content after an account
switch, and the repeated page cache's FTS rowids. The Home case ran in a Debug
`build-app.sh` bundle through a temporary `--home-only` early exit that was
removed before committing, and the Home module then passed with zero failures.
The other four ran their targeted suites plus the full package suite (287
XCTest, 89 protocol and 406 core tests, all passing). Four of seven bounded
LongCat 2.5 audits produced no output within their limit; the three that
completed were checked against the cited code before any entry was kept. No
live Raven connection, signed Release run, Instruments trace or screenshot
came from this worktree; CI carries the native checks.

## 13.13 Epic-chicken task-pass verification

`swift build --target NevermoreApp` passed on each branch, and
`swift test --triple "$(uname -m)-apple-macosx26.0"` passed 406 tests in
34 suites on `fix/thread-inspector-refresh`, including the new
`testMessagesBeforeBoundaryReadsTheOlderPage`. Unpackaged Debug
`--demo --self-check` runs recorded 1,441 to 1,442 passes: #184 and #178
each failed only the expected packaged-resource check, and #170 added the
two documented shared-desktop press flakes in an earlier run. The first
#170 run exposed an observer token that was not retained and a demo
early-return that skipped registration; both were fixed before the
passing rerun. #186 adds no self-check because its mutation path needs a
loopback server; the change is build-verified and CI carries the suite.
No live Raven connection,
signed Release run, Instruments trace or GUI screenshot came from this
worktree. All four branches went through at least two GLM rounds; the
confirmed findings (observer retention, cancellation, paging boundary,
receipt band and dedupe, visit error visibility) were fixed, and the rest
were declined with code evidence in the PR threads.

---



---

# Appendix C. Deep-model pass of 2026-11-23 (consolidated findings)

Source: `tmp.md` from the `epic-chicken-mine` worktree, merged here. The pass
combined one full self-review with five bounded LongCat 2.5 audits (A:
transcript/window, B: composer, C: core/protocol, D: Home/Search/collections/
panels, E: shell/theme/onboarding). Tags: `[V]` verified in code, `[H]` high
confidence, `[P]` plausible. Items implemented by this pass carry their PR in
§1 and are marked DONE; the §1 table is authoritative for each PR's merge
status (final: all 29 implemented PRs merged; #132 closed as a duplicate of
#155; #154 and #162 closed as false positives, §12). Two helper findings
turned out to be false positives (§12). Everything else is open backlog.

## 15.1 Transcript and window (audit A)

- "Reply in Thread" offered inside a thread creates a nested thread
  server-side — DONE, #169 (menu, hover bar, menu validation and VoiceOver
  actions all gated; `openThread` in a thread replies in place).
- Message actions were offered on System events — DONE, #169 (System rows get
  only copy commands, matching Raven web).
- Hover bar is not repositioned when a render reflows text without scrolling —
  DONE, #212 (the layout callback follows the message while the pointer is
  inside; `placeHoverBar` already refuses a message outside the readable
  band). It could point at one message while its buttons act on another
  (ConversationWindow.swift:1330,:1351, ConversationShell.swift:1092-1149). [H]
- Thread inspector has no reply composer (Raven web's ThreadDrawer has one)
  (ThreadInspector.swift:41-62). [V]
- Anchored open never resumes auto-follow at the live edge; `requestedAnchor`
  is cleared only by followLatest/loadEarlier/deletion
  (ConversationWindow.swift:1407, UnreadAffordance.swift:10). [P]
- Thread inspector restores its selection by raw character offset
  (ThreadInspector.swift:113). [V]
- Context menu's "Open Code Reader…" re-parsed the message HTML — DONE, #168
  (uses `session.messageDocument(for:)`).
- Reply chosen while editing another message is silently dropped by the edit
  save, then reappears as a banner (ConversationWindow.swift:1912). [V]
  DONE, #187 (opus55 status check).

## 15.2 Composer (audit B)

- Ordered-list renumber after leavingBlock / whole-line delete — DONE, #179.
- `sendGIF` could post the same GIF twice — DONE, #133 (`acceptingGIFs` keyed
  by channel + body, held through delivery and released in `release()`).
- Menu-driven caret format left the toolbar stale — DONE, #138 (refresh only
  when `sendAction` was handled).
- Formatting commands act only on the first of multiple selections
  (ConversationWindow.swift:142 etc.). [V] See 1.5.
- `MarkdownSourceFormatting` does not escape the selection. [H] DONE, #211
  (merged `eb78b6e`).
- Clear Formatting leaves inline-code background — DONE, #213 (the shared
  editing code color is removed with the font); list/quote commands only add,
  never unwrap; dead in Markdown mode (ComposerFormatting.swift:22,:67). [V]
- `pasteLinkingAddresses` multi-selection span bug (ComposerLinks.swift:261). [H]
- Formatting buttons lack VoiceOver on/off state
  (ComposerFormattingBar.swift:87) [H]; composer placeholder not AX-exposed
  (ConversationWindow.swift:40) — DONE, #188.
- `insertText` stale replacementRange after `prepareForTypedText`;
  undo checkpoint on rejected edit (ComposerTyping.swift:280). [P]
- Table cell editor has no mentions; inserted table rows/cols drop alignment
  (EditableRichTable.swift:70,:95); table at draft end not clickable to edit
  (ComposerTables.swift:34). [P]/[H]

## 15.3 Core and protocol (audit C)

- Buffered responses enforced the byte cap before status classification —
  DONE, #159 (`readBounded`; oversized 401 now refreshes, oversized 403 maps
  to its real status, padded error bodies still classify `exc_type`).
- v2 FTS migration never backfills `messages_fts` (Store.swift:241) — latent. [V]
- Download lease (512 MiB) covers streamed saves, not inline images/GIFs/
  avatars (DownloadedAttachment.swift:91). [V]
- `LinkPreviewLoader.imageData` lacks in-flight coalescing — DONE, #208
  (concurrent asks share one task, as `preview(for:)` does). [V]
- Global 8 MiB RPC cap. [P]
- `MessageDocumentCache` parses before the cacheability check (:61) — parse
  is needed for rendering, so only the cost walk could move; low value. [V/P]
- `ReleaseCheck` drops manifest sha256/size from `ReleaseOffer` (dead API). [V]
- Store recovery / v3 migration aborting on one bad payload — DONE, #185.
- Real-time Task ordering, `SiteOrigin.normalize` loopback/port edges, PKCE
  constant-time compare, JSONValue payload bound, close GRDB queue in deinit. [P]

## 15.4 Home, search, collections, panels (audit D)

- `refreshAfterInflight` "shadowing" — FALSE POSITIVE, see §12.
- `CollectionWindow.restrictRevoked` does not drop `deletedIDs` rows. [V]
- PollWindow transient refresh failure erases the poll. [H] (product call)
  See 1.2 (opus55 E5).
- Empty poll retraction reported success — DONE, #151 (`PollError.noVote`).
- Home Mark All Read skipped conversations with no reported latest — DONE,
  #148 (falls back to the newest cached message; acted/skipped/unreadable
  reported truthfully).
- Attachment window showed saved-file actions before saving — DONE, #152.
- Home People card on `.failed` — DONE, #172.
- `SearchSideColumn.cancel` status clear — DONE, #173.
- Scheduled "Edit Text…" is a no-op for attachment-only messages. [H]
- SearchSideColumn silent when the parent thread is deleted. [V]
- CodeReaderWindow closes on any validate error. [H]
- MemberRoster per-keystroke refold — DONE, #183 (`SearchIndex`).
- Search preview cache — DONE, #174 (LRU).
- Home row date formatter per row + missing year — DONE, #171.

## 15.5 Shell, theme, onboarding (audit E)

- "writeHistory wedge" — FALSE POSITIVE, see §12.
- Re-login invalidating before the Keychain save — DONE, #163.
- Wrong-account "Mark All Notifications Read" — DONE, #164.
- clearHistory leaving decoded GIFs/link previews — DONE, #167.
- Window restoration saves only conversation windows, not collection
  windows (Inbox/Threads/…) (App.swift:169). [V] See 1.2 (opus55 F2).
- `lastConversation` is memory-only; Dock reopen after quit lands on Home —
  DONE, #215 (`LastConversationStore` persists one encoded value, restores it
  only when its account loaded, and clears it when the account is forgotten).
- Account removal purges window restoration before knowing removal succeeded
  (App.swift:334). [V]
- Theme taglines in the gallery tooltip/AX help — DONE, #182.
- Theme ornaments redraw on every live-resize frame
  (ThemeBackdropView.swift:126). [H] See 1.3.
- Keyboard Shortcuts window is hand-written and already drifts (missing ⌃⌘G)
  (NativeShell.swift:106) — DONE, #190: generated from `NSApp.mainMenu`, HIG
  modifier order (⌃⌥⇧⌘), correct function-key glyphs, F1–F35 labels.
- `--demo` never activates the app (App.swift:123) — DONE, #189.
- Theme-editor drags re-apply chrome to every window per step
  (ThemeIntegration.swift:19). [H] See 1.3 (opus55 F3).

## 15.6 Own-pass findings beyond the audits (from tmp.md §2)

- `deliverNotification` bypassed the `read` seam — DONE, #132 (now reads via
  `read`, page widened to 50).
- `message_deleted` durability is fire-and-forget (Session.event spawns an
  unawaited delete task). [P]
- `Session.stop()` leaves `realtimeLive` true and does not clear
  draft-related caches (`draftChannelIDs`, `composerModes`, `sharedTextStorage`,
  `draftUndoManagers`, `draftRevisions`, `pendingVisitWrites`,
  `approvedOldSends`, `mentionedChannels`) — DONE, #219. [P]
- `App.add` switches `windows.last`, not the frontmost window (App.swift:248)
  — related owner question in §11 item 8. [V]

## 15.7 Novel ideas from this pass (additions to §9)

- Restoration feather: fly one feather from the sidebar onto a restored
  conversation row (reuse `UnkindnessController.fly`); static under Reduce
  Motion.
- Day-ink divider: deterministic subtle ink tint derived from the calendar
  date for the day divider / floating day pill.
- Account-switch flight: the old account's perched raven flies off and the new
  account's arrives when a window switches accounts.
- Ink-bleed theme cards: one-shot ink-bleed edge on gallery cards when first
  shown/hovered.
- Feather drag cursor while carrying a sticker/emoji.
- Ink anchor for Jump to Latest: a feather in the gutter at the parked
  position plus one-shot "Back to where you were" (extends NM-17, §9.2).
- Inspector reply perch: a narrow glass-quill composer sliding up from the
  thread inspector footer with the root message as reply context.
- System events as quiet centered ink rules with a quill mark and no actions.
- Day-pill shadow + feather left at the divider when crossing into a new day.
- Hover-bar ink blot: a press leaves a brief wet-ink blot that dries into the
  button highlight, tying into the Wet Ink send animation.

## 15.8 Verification notes for this pass

- Every PR branch was built and the full suite run locally
  (`swift build` / `swift test --triple "$(uname -m)-apple-macosx26.0"`,
  406 tests / 34 suites on the base, plus new tests where the target is
  package-testable: RavenClient boundary tests, SerializedWriteChain tests,
  SearchIndex equivalence, Store recovery/migration corruption tests).
- GLM review findings were addressed per PR (page widened to 50 with a
  boundary self-check, guard held through delivery, named error-body cap plus
  lenient error decode, truthful mark-read summary, cache-key calendar
  identifier, hoisted renumber anchors, sendAction-gated toolbar refresh).
- Two helper findings were closed as false positives after review (§12).
