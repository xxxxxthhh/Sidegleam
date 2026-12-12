# News

Personal-mode reader for RSS and Atom feeds that the user adds. It is not available in Demo. `NewsView(chinese:)` is mounted only after the user explicitly switches to Personal.

## User flow

1. Add a feed address in the sidebar. Only `https://` addresses are accepted. Only public sources are supported. Addresses containing a user name, password, query or fragment are rejected. Never enter tokens in paths. Each AI endpoint has a separate Keychain entry. Adding the same address twice returns the existing source.
2. Click **Refresh** (all sources) or use a source's context menu (**Refresh this source**). Nothing is fetched automatically: no timer, no fetch on launch, no background work.
3. Stories from all sources appear newest first. Undated stories follow the dated ones in feed order. Select a source to filter.
4. The reader shows the title, source, date and the plain-text feed snippet. **Open source** opens the story link in the default browser. Only `http`/`https` links with a host can be opened.
5. **Save** stores the story under **Saved**. Saved items keep their title, source, date and link and outlive their source.
6. Optional AI summary (off by default, see below).

## Feed validation

- Accepted roots: `rss` (it must contain a `channel`), `rdf:RDF` (RSS 1.0) and Atom `feed`. A valid feed with no items counts as success.
- Rejected as failures: empty bodies, bodies over 5 MB, non-2xx HTTP status, malformed XML, and well-formed XML with any other root, such as an XHTML login page or an `<error>` document.
- Any `<!DOCTYPE` or `<!ENTITY` declaration (case-insensitive) is rejected before parsing. External entities are never resolved (`shouldResolveExternalEntities = false`). Limitation: old feeds that ship a DOCTYPE are refused.
- A failed refresh keeps the last good stories for that source and shows the error next to it.
- Story identifiers come from feed data only: `guid`/`id`, otherwise the link, otherwise title plus date. Stories with duplicate identifiers are all kept, with a `#n` suffix. No story is dropped. Snippets are cut at 2,000 characters.

## Storage and privacy

- State lives in `~/Library/Application Support/Sidegleam/News/news.json`: sources, saved items, the last good parse of each source and the AI settings (enabled flag, endpoint, model). The file is first read when the Personal News view appears and first written on the first change. Nothing is shared with the predecessor app.
- Saved items do not copy snippets.
- Feed requests go through the shared `WebClient` (HTTPS only, no redirects), with cookies off and no credentials.
- Leaving the view cancels in-flight feed and summary requests.

## Optional AI summary

- Turned on in **AI summary** settings. The user supplies an OpenAI-compatible `chat/completions` HTTPS endpoint (default `https://api.openai.com/v1/chat/completions`), a model name and an API key. The key is saved to the `Vault` (Keychain) under an account scoped to the exact endpoint, only when the user clicks **Save key to Keychain**. It never goes into `news.json`.
- Flow: select a story, click **Prepare summary request…**, review the exact endpoint, headers (key redacted) and JSON body, then click **Send**. The previewed bytes are the bytes sent. The Vault is read only at that click.
- Only the selected story's title, source, date and feed snippet are sent. Links, other stories and saved items are never sent.
- There are no retries and no fallback provider. Errors are shown as they arrive. The summary is shown as model-generated, is never saved, and never changes, renames or removes stories.

## Limitations

- The reader shows feed snippets only. It does not fetch full article pages.
- No scheduled refresh, unread state, OPML import or search.
- Date parsing covers RFC 822 variants and ISO 8601. Other formats show as "No date".

## Tests

`Tests/SidegleamTests/NewsTests.swift` uses inline fixtures and a scripted fake `WebClient`. It covers: RSS, RDF and Atom parsing; empty feeds; XHTML and XML error pages; DOCTYPE/XXE rejection; malformed, empty and oversized bodies; duplicate identifiers; address and link validation; HTTP and transport errors; cache retained across failed refreshes; persistence round trip; saved items without snippets; cancellation; the summary request body, validation and response parsing; key requirement; and no send on prepare.
