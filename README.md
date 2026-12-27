<img src="App/Assets.xcassets/AppIcon.appiconset/icon.png" width="96" alt="">

# Folio

A reader for iPhone Duo. Books, papers, Substacks and blogs, set like a printed page, with someone to talk to on the facing one.

![Folio open](shots/open.png)

`./build.sh` builds for the Simulator, `./build.sh phone` for an iPhone. The project file is generated from `project.yml` by XcodeGen.

- `Web/reader.js` lays out the pages: Knuth-Plass line breaking, hanging punctuation, a shared line grid, its own page breaks.
- Papers are divided at their headings and set a part at a time. Their formulas are drawn by KaTeX over the original text, which stays as it was, so a highlight never loses its words.
- `App/` is the app. `Companion.swift` is the conversation, `Brains.swift` connects ChatGPT and Claude.
- `App/Kit.swift` holds the two voices: `Font.book` for the book's own words, `Font.ui` for everything the app says. What isn't the book lies over it on white (`Look.sheet`).
- `App/LibraryView.swift` is the library, `App/Covers.swift` finds each cover.
- `App/Names.swift` finds what a book writes with a capital; the brain says once which of it is someone, somewhere or something, and `App/Whisper.swift` tells you who when you touch them.
- `App/Ideas.swift`, `App/IdeaView.swift` and `App/NotebookView.swift` are what you think while reading a paper, and what to do about it.
- `App/Commonplace*.swift` is Highlights: every passage you mark, the threads between them, the cards you share. A plain copy is kept in the app's folder in Files.
- `Share/` is the button in the share sheet.

EB Garamond is by Georg Duffner and Octavio Pardo, Literata by TypeTogether (both OFL). Formulas are KaTeX (MIT). Article extraction is Mozilla's Readability (Apache 2.0). *Beyond Good and Evil* is the public-domain edition by Standard Ebooks.
