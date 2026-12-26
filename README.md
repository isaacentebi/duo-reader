<img src="App/Assets.xcassets/AppIcon.appiconset/icon.png" width="96" alt="">

# Folio

A reader for iPhone Duo. Books, papers, Substacks and blogs, set like a printed page, with someone to talk to on the facing one.

![Folio open](shots/open.png)

`./build.sh` builds for the Simulator, `./build.sh phone` for an iPhone. The project file is generated from `project.yml` by XcodeGen.

- `Web/reader.js` lays out the pages: Knuth-Plass line breaking, hanging punctuation, a shared line grid, its own page breaks.
- `App/` is the app. `Companion.swift` is the conversation, `Brains.swift` connects ChatGPT and Claude.
- `App/Kit.swift` holds the two voices: `Font.book` for the book's own words, `Font.ui` for everything the app says. What isn't the book lies over it on white (`Look.sheet`).
- `App/LibraryView.swift` is the library, `App/Covers.swift` finds each cover.
- `App/Commonplace*.swift` is Highlights: every passage you mark, the threads between them, the cards you share. A plain copy is kept in the app's folder in Files.
- `Share/` is the button in the share sheet.

EB Garamond is by Georg Duffner and Octavio Pardo, Literata by TypeTogether (both OFL). Article extraction is Mozilla's Readability (Apache 2.0). *Beyond Good and Evil* is the public-domain edition by Standard Ebooks.
