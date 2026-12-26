<img src="App/Assets.xcassets/AppIcon.appiconset/icon.png" width="96" alt="">

# Folio

A reader for iPhone Duo. Books, papers, Substacks and blogs, set like a printed page, with someone to talk to on the facing one.

![Folio open](shots/open.png)

`./build.sh` builds for the Simulator, `./build.sh phone` for an iPhone. The project file is generated from `project.yml` by XcodeGen.

- `Web/reader.js` lays out the pages: Knuth-Plass line breaking, hanging punctuation, a shared line grid, its own page breaks.
- `App/` is the app. `Companion.swift` is the conversation, `Brains.swift` connects ChatGPT and Claude.
- `App/LibraryView.swift` is every book as a line: what you've read, what's ahead, and what you marked.
- `App/Commonplace*.swift` is Red: every passage they mark, the threads between them, the cards they share. A plain copy is kept in the app's folder in Files.
- `Share/` is the button in the share sheet.

EB Garamond is by Georg Duffner and Octavio Pardo, Literata by TypeTogether (both OFL). Article extraction is Mozilla's Readability (Apache 2.0). *Beyond Good and Evil* is the public-domain edition by Standard Ebooks.
