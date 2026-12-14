# Changelog

## v1.0 — 2026-12-13

First full release. It includes every v0.7 change listed below, which was not published as a separate release.

### Changelog

- Check GitHub for a newer version at launch and show its changelog, with Update Now, Later and Skip This Version.
- Download, verify, install and relaunch in one step when Update Now is chosen; a staged update is offered again on the next launch.
- Add LX3 download codes for encrypted resource catalogs hosted on Catbox; the code is the only key that opens them.
- Choose resources by language, by type within a language or one by one before downloading; only ticked resources and their required companions are installed.
- Download resources split into several parts, verify every part, chunk and file, and resume an interrupted download.
- Add `scripts/publish-catbox-catalog.py`, which encrypts each resource with its own key, splits it below Catbox's file limit and issues the download code.
- Existing LX1 and LX2 download codes keep working.

### Bug reports

[Open an issue](https://github.com/EstebanPdNS/Libron-X/issues/new?template=bug_report.md) with the app version, macOS version, reproduction steps and a screenshot or available logs. Remove private paths and personal content. Do not attach books or license files.

## v0.7 — 2026-10-29

### Changelog

- Add a passage guide for relevant references, commentaries and dictionaries, with source-backed navigation and coverage notices.
- Organize favorites in folders, import original favorites and reopen supported original locations.
- Add nine numbered reading bookmarks and navigate to the previous or next note or highlight, including with keyboard shortcuts.
- Search notes and highlights by content and source.
- Add highlight, underline, strikethrough and outline styles with customizable marking palettes.
- Improve imported HTML note editing, including inherited styles and colors, while retaining the original content.
- Create notebook reports with source citations and print layouts.
- Edit and organize verse lists, retain the selected Bible edition and display available verse text.
- Create reading plans, distribute readings over dates, show pending readings and export them to calendars.
- Navigate daily devotionals and keep local prayer lists.
- Practice Scripture memory with passages from installed Bibles and saved progress.
- Create study assessments and optional Bible word searches.
- Save searches and portable search documents, reuse word lists and reference ranges, and review search history.
- Extract Bible references from documents and clipboard text.
- Add transliteration and conversion tools for search and Bible copy.
- Copy Bible passages from supported LSF, LLS, e-Sword and structured EPUB editions, including supported notes and formatted text.
- Edit and save Bible-copy templates, preview rich output, copy it and export it as TXT, RTF or HTML.
- Preserve citation and note identities in Bible-copy output and check source boundaries before copying.
- Add a sermon archive, personal document history and recovery as independent copies.
- Collect source-linked excerpts in a research inbox.
- Copy and reopen Libron-X location links, including in web-backed readers and from a closed app.
- Check library resources, indexes, conversions and unresolved personal references in a library health panel.
- Convert biblical weights and measures with documented units.
- Add a keyboard command palette, focused reading mode and personal home view.
- Reorganize the search interface and refine native Liquid Glass controls, spacing and text direction.
- Improve dictionary search and bound memory and processing for Bible copy, library health checks and EPUB caching.
- Preserve unsupported imported note objects and unrecognized original favorite commands without inventing destinations.

### Bug reports

[Open an issue](https://github.com/EstebanPdNS/Libron-X/issues/new?template=bug_report.md) with the app version, macOS version, reproduction steps and a screenshot or available logs. Remove private paths and personal content. Do not attach books or license files.

## v0.6 — 2026-10-28

### Changelog

- Compare passages, chapters or books across selected Bible editions.
- Choose the base edition and recalculate differences when it changes.
- Highlight additions, substitutions and omissions while preserving the original verse text.
- Choose whether case, accents and punctuation affect comparison.
- Distinguish missing verses from editions whose coverage could not be verified.
- Open a compared verse in its original edition and export the report as CSV.
- Show search distribution charts by book, chapter or custom Bible ranges.
- Choose an edition and count results or retained occurrences in each group.
- Inspect grouped search results and open their exact source locations.
- Page through large charts and identify partial search coverage.
- Export search occurrences and metadata matches to CSV with context and source identities.
- Check source files before export and prevent exports from replacing library resources.
- Edit notes with bold, italic, underline, lists and links.
- Undo and redo note edits and reopen their saved rich text.
- Import HTML note formatting while retaining the original source representation.
- Keep unsupported HTML objects in the original source and show an editing notice.
- Create nested notes and move notes with their subnotes between notebooks.
- Reorder and sort notes by title, reference or modification date.
- Duplicate selected notes and edit author, type, style and tags.
- Preserve surviving children when a selected parent note is deleted.
- Use compact Liquid Glass study headers, search fields and result actions.
- Unify resource, collection, association, priority and download controls.
- Update dictionary navigation, image-viewer controls and pane-layout actions.
- Apply interface direction consistently to study sheets and popovers.
- Add a translated overview of this version in Settings.

### Bug reports

[Open an issue](https://github.com/EstebanPdNS/Libron-X/issues/new?template=bug_report.md) with the app/macOS versions, reproduction steps and available logs or screenshots. Remove private content; do not attach books or license files.

## v0.5 — 2026-10-21

### Changelog

- Open independent Bible commentary panes and switch resources in place.
- Follow the active Bible or choose a specific source, with pause and workspace restoration.
- Read whole-chapter notes with explicit verse ranges, linked articles and original illustrations.
- Follow actual verse scrolling across chapter changes and retain the next-note behavior of study Bible companions.
- Present illustrated commentary with native text/image split views and image enlargement.
- Preserve blue underlined references, compact pinned note cards and Liquid Glass controls.
- Normalize original note markers and assemble overlapping chapter fragments in source order.
- Delete automatic Bible groups by language persistently and restore them when needed.
- Resolve ranges ending in explicitly named numbered books, including Samuel and Corinthians.
- Add an optional native public-domain commentary pack: Barnes, Clarke, Jamieson–Fausset–Brown, Matthew Henry Concise and Wesley.
- Choose and cycle commentaries that cover the current Bible reference.
- Cycle matching commentaries with keyboard arrows.
- Adapt commentary controls to narrow panes while retaining overflow actions.
- Open commentaries from the Library as synchronized commentary readers.
- Download encrypted resource collections by pasting an LX2 code.
- Resolve public Icedrive file links without an account and refresh expiring download addresses.
- Support direct HTTPS downloads and public Filen file links.
- Show per-resource progress, outcomes and download errors.
- Cancel downloads and continue later by repeating the same code.
- Retry transient network failures automatically.
- Verify encrypted objects, decoded files and completed resource packages.
- Skip verified resources already installed.
- Reuse verified cached objects across collections and when repairing resources.
- Back up replaced packages and roll back failed installations.
- Install collection dependencies and supplied reading fonts.
- Refresh the Library automatically after collection installation.
- Prepare compressed, deduplicated and encrypted collection catalogs and file objects.
- Link personal notes to their selected source text without modifying the resource.
- Open pinned personal-note previews and jump directly to editing.
- Validate note anchors against the source text before displaying links.
- Rename notes and delete selected notes with confirmation.
- Create a note directly with Command-N and focus its editor.
- Sort Library columns by their displayed values with stable ordering.
- Use searchable native choosers for Bibles, dictionaries and commentaries.
- Filter resource choosers by title, author, language or filename.
- Open chooser selections with double-click, Enter or the Open button.
- Switch Bible groups or open a selected version in a new reading pane.
- Look up the current word in the explicitly selected dictionary.
- Show or hide Strong numbers where a linked annotated edition is available.
- Restore the Strong-number setting with saved workspaces.
- Resolve original edition aliases after library package organization.
- Organize native resource names, metadata, Strong companions and commentary indexes with publishing tools.
- Open a new reading pane with Command-T.
- Close the active reading pane with Command-W while keeping the desktop open.
- Focus in-resource search with Command-F.

### Bug reports

[Open an issue](https://github.com/EstebanPdNS/Libron-X/issues/new?template=bug_report.md) with the app version, macOS version, reproduction steps and a screenshot or available logs. Remove private paths and personal content. Do not attach books or license files.

## v0.4 — 2026-10-18

### Changelog

- Search the managed library with persistent, source-bound indexes.
- Create and edit manual collections of mixed resources.
- Build automatic collections from saved metadata rules.
- Configure resource priorities for dictionary and reference lookup.
- Search collections, selected resources or open readers.
- Report searched, skipped and unsupported resources explicitly.
- Find edition-aware Bible references in books and personal study documents.
- Cache reference indexes and verify source identity before opening results.
- Limit Bible searches to passages, books or saved verse lists.
- Combine proximity and order queries by words, characters or verified verses.
- Search supported resource fields and select the exact matching text.
- Find approximate literal phrases with selectable edit limits.
- Browse occurrences with aligned context and direct reader navigation.
- Group and sort search occurrences.
- Stream results and adjust search limits.
- Pause, resume or cancel running searches.
- Manage ordered alternative and companion resource associations.
- Navigate associations by headword, article or Bible reference.
- Import original associations with provenance and explicit edition resolution.
- Generate bibliographies for the library, collections or selected resources.
- Export bibliographies with source provenance.
- Format and copy citations using Catalog, Chicago author–date and MLA book templates.
- Review exact duplicates and possible editions.
- Hide and restore resources without deleting their packages.
- Keep clicked note cards open with Liquid Glass reading actions.
- Use blue underlined links without underlining whole verse bodies.
- Preserve native EPUB study indexes, notes, images and tables when copying packages.
- Restore Bible selectors and keyboard version switching across supported native Bibles.

### Bug reports

[Open an issue](https://github.com/EstebanPdNS/Libron-X/issues/new?template=bug_report.md) with the app version, macOS version, reproduction steps and a screenshot or available logs. Remove private paths and personal content. Do not attach books or license files.

## v0.3 — 2026-10-17

### Changelog

- Use standard reader panes for dictionaries.
- Bundle twelve offline dictionaries across four languages.
- Add native lookup routing for pressure gestures.
- Expand resource properties and file details.
- Normalize imported typography and theme-aware colors.
- Preserve supported tables, links, images and rich text.
- Add conversion reports and command-line import audits.
- Add compact half-window and corner layout menus.
- Animate pane arrangements and respect Reduce Motion.
- Cycle matching dictionaries with toolbar and keyboard arrows.
- Add shared reader controls, overflow actions and contextual help.
- Add native .libron reader content databases.
- Add structured Bible positions.
- Add persistent dictionary indexes and an automatic dictionary group.
- Restore saved workspaces after asynchronous library loading.
- Add book, chapter and verse navigation with Enter lookup.
- Add Bible selectors and preserve passages across versions and groups.
- Add direct note controls.
- Add four highlight swatches and selection erasure.
- Adjust text zoom in five-point increments.
- Use one reading background and activate panes from blank space.
- Show Bible references beside article positions.
- Prioritize active-pane borders and stabilize resize cursors.
- Add elastic edge snapping between reader panes.

### Bug reports

[Open an issue](https://github.com/EstebanPdNS/Libron-X/issues/new?template=bug_report.md) with the app version, macOS version, reproduction steps and a screenshot or available logs. Remove private paths and personal content. Do not attach books or license files.

## v0.2 — 2026-10-17

### Changelog

- Add reader resizing from every edge and corner.
- Add drag-to-edge pane placement.
- Add per-pane placement menus.
- Add a 0–300% reading zoom.
- Add system font selection.
- Add versioned .libron packages and readable filenames.
- Preserve source payloads, indexes and identities; detect duplicates.
- Add e-Sword Bible, dictionary, commentary and book import.
- Add EPUB import and reading.
- Add optional original backups and conversion preferences.
- Add categories, languages, authors, dates and source metadata.
- Add field provenance and pending metadata.
- Add customizable library columns and metadata filters.
- Add language sorting, language search and group scopes.
- Add automatic Bible groups by language.
- Add floating lookup and an internal dictionary panel.
- Follow selected words in dictionary lookups.
- Redesign the library with native Liquid Glass controls.
- Add contextual help with native vector diagrams.
- Localize help across ten interface languages.
- Add content-sized help windows.
- Add library folder and import actions.
- Reorganize Settings, installation details, release notes and app icons.
- Add verified GitHub updates with Stable and Beta channels.

### Bug reports

[Open an issue](https://github.com/EstebanPdNS/Libron-X/issues/new?template=bug_report.md) with the app version, macOS version, reproduction steps and a screenshot or available logs. Remove private paths and personal content. Do not attach books or license files.

## v0.1 — 2026-10-16

- Initial public beta.

## Bug reports

[Open an issue](https://github.com/EstebanPdNS/Libron-X/issues/new?template=bug_report.md) with the app version, macOS version, reproduction steps and a screenshot or available logs. Remove private paths and personal content. Do not attach books or license files.
