# auxForever 0.10.1 — Gateway Port 1

## Source and scope

- The complete working `aux-addon(2).zip` was used for the auction wire protocol and page-scanning semantics. SHA-256: `12b4d61429f16368fa0740bd0a54298d08d14a6b6140ef61930d98c58e49cef2`. All 42 TOC entries are present in this source archive.
- The UI, modules, settings and profit calculation come from auxForever 0.10.1 Legacy Port 2. This is an adapter into the newer UI, not a byte-for-byte copy of the working addon's Lua 5.0 module system.

## Changes

- Normal Search and Post listing refresh submit the working addon's `OctoAux` `Q` request with real zero-based server page numbers, receive `H`, `R`, `E` messages and process 50-auction pages sequentially with a minimum 300 ms request spacing. Neither the native browse/search functions nor native throttle readiness are used in these listing retrieval paths.
- Fast mode and Sniper aggregate gateway pages into item summaries; expanded rows and direct item-key refreshes use name queries and client-side ID/suffix matching. Full Scan reads legacy pages instead of native ReplicateItems. These broad scans may be substantially slower than native item summaries or replicate. The existing Full Scan cooldown and UI are preserved; safety caps are 10,000 pages and 2 hours for Full Scan, 30 minutes for other page walks. Categories from the newer UI are mapped to common server filter fields and locally filtered where needed. Name/exact searches apply the existing validator.
- Only explicit busy responses are retried. A silent timeout does not resend a potentially outstanding query because the gateway has no request ID. Late answers are drained before another request. If the previous response never arrives, relog to clear the transport state. Duplicate/malformed/truncated pages, changing total counts and missing item metadata prevent a complete scan result; partial results must not enable Post automatic pricing or overwrite complete market views.
- Records retain real stack counts, auction IDs (internally negative to segregate gateway IDs), prices, seller names, item links, and time-left bands. Buy-bar confirmations use real stack counts. Gateway bids/buyouts use the supplied addon's `B` message with total stack price, not native PlaceBid. They are never retried automatically. This adapter requires a matching auction ID and action code in the `A` reply before reporting success; the working addon ignored the ID field, so real confirmation format remains unverified. Check mail/listings if a bid/buyout times out.
- Retained modern and classic UI themes, filters, saved searches, live mode, shopping lists, recipe/container tools, Sniper, market history, inventory, ledger, gamepad, profit vs vendor and all other existing auxForever modules. Selling, owned-auction and bid-list management still use the existing native APIs; they are not migrated to `S`, `O` and `I` in this build. Native commodity partial-quantity purchasing is not used for gateway listings: their whole stacks must be bought as listed. This is not a claim of complete live feature compatibility.
- `/aux throttle` now prints gateway registration, request and response counters, busy/timeouts, malformed rows and pending state, followed by the native state for comparison.

## Installation and verification

Completely exit WoW Forever, remove the old auxForever installation folder, and install this folder. Disable the separate working `aux-addon` before enabling auxForever because both use the same OctoAux communication prefix. Preserve SavedVariables. Restart and disable optional auto Full Scan initially (`/aux auto scan off`). Enable Lua errors (`/console scriptErrors 1`), run a single item-name search, then `/aux throttle` and share the output if it fails. Check that the version is `forever-0.10.1-gateway-port1`.

Validation: 51 Lua files syntax-checked with texluac. The focused upstream mock startup/integration harness passed 25 checks in each of Modern and Classic themes (50 checks total). Tests cover native throttle false, real two-page traversal, stack pricing, Fast mode, direct key refresh, abort and late replies, busy retry, partial results, matched bid acknowledgement, Full Scan, exact validator, missing metadata, duplicates and timeout. All TOC entries exist. Lua 5.3 compatibility shims were used for the mock harness, not a real WoW client. The entire upstream native-API regression suite was not run because search transport semantics changed. In-game protocol delivery and transactions are not yet verified.

## Gateway Port 2 — item-specific listing recovery

- Baseline: Gateway Port 1, with the same OctoAux protocol, request interval, page traversal, buying/bidding, selling backend and UI. No native search fallback introduced.
- Ordinary unenchanted items without random properties or suffix factors can use numeric item ID metadata if the reconstructed legacy item string is unavailable. Random-property gear is never substituted with a base link. Standard item lookups also try numeric ID before falling back to stored cache data.
- Deduplicated per-page item-data requests and increased the bounded metadata wait from three to eight seconds.
- Keep validated rows from a completed H/R/E page even if another row is malformed or missing; the scan remains incomplete, and automatic Post pricing and complete market views remain disabled. Signed low owner/bidder GUIDs are normalized to unsigned 32-bit values. No other wire numeric restrictions relaxed.
- Post listing searches use the selected bag item's ID to validate matches, querying the live base name without the filter parser's inferred categories or name mapping. Direct gateway refreshes prefer the full price key when available to distinguish named variants.
- `/aux throttle` now includes the last wire query, last page row counts and unresolved item IDs for diagnosis. Header middle field is reported but not treated as a new protocol requirement.
- Validation: 51 Lua files syntax-checked with texluac; 37 focused mock tests per UI theme (74 total), including simulated Imperial Topaz and Elixir of Greater Strength metadata lookup failures, partial-page recovery, signed owner GUIDs, late metadata, diagnostic output and retained prior tests. Item IDs used for the named mock fixtures are illustrative, not verified live-server IDs. Live server payloads for the affected items have not been collected, so the exact cause is unconfirmed. No live game or full upstream regression test performed.

## Local changes: vendor Sniper and posting in stacks

- Sniper, Vendor mode: each auction on the pages is judged by itself, vendor price x stack count - buyout of that stack, against its own minimum profit per buyout. Unknown vendor prices and auctions without a buyout are left out, gray items are included. No extra requests. `sniper_mode` and `sniper_vendor_profit` in the account settings.
- Post: stackable items have a stack size (kept per item) and a number of stacks. `core/stack.lua` makes bag stacks of exactly that size first; it never posts. Each click on Post then calls the native `C_AuctionHouse.PostCommodity` once, with that bag stack, the stack size and the price per item.
- The native call has worked on this server (items left the bags), but how the server stores a partial stack and its price has not been seen. So posting stops when a different number leaves the bags, or when the first stack shows up in the listings with another count or total price, until the next /reload.
- The original addon's `S` message is not used: its format is not in this repo.
