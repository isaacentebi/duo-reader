<img src="App/Assets.xcassets/AppIcon.appiconset/icon.png" width="96" alt="">

# Folio

A reader for iPhone Duo. Books, papers, Substacks and blogs, set like a printed page, with someone to talk to on the facing one.

![Folio open](shots/open.png)

`./build.sh` builds for the Simulator, `./build.sh phone` for an iPhone. The project file is generated from `project.yml` by XcodeGen.

- `Web/reader.js` lays out the pages: Knuth-Plass line breaking, hanging punctuation, a shared line grid, its own page breaks.
- A paper is there twice. `App/PDFPages.swift` shows the authors' own pages on the open phone, their margins cut away by `App/Original.swift`. The page engine shows the same words as text on the closed one, divided at the headings, with formulas drawn by KaTeX. `App/Twin.swift` ties the two word by word, and `App/PaperPages.swift` goes from one to the other. Everything kept about a paper is kept by its place in the text.
- A comic is a PDF that is mostly drawing. `App/Lettering.swift` spots one, reads its lettering once and lays it invisibly over the untouched pictures, so it can be highlighted and searched. The page keeps its own black and white, two touches go close to a panel, and the companion is shown the pages you're looking at.
- `App/Guide.swift` has the brain read a paper once and say where to go in it; `App/Itinerary.swift` shows the way.
- `App/` is the app. `Companion.swift` is the conversation, `Brains.swift` connects ChatGPT and Claude.
- `App/Kit.swift` holds the two voices: `Font.book` for the book's own words, `Font.ui` for everything the app says. What isn't the book lies over it on white (`Look.sheet`).
- `App/Finds.swift` is the search in Add: arXiv, put in order by Hugging Face and INSPIRE, who know which paper everybody means, Project Gutenberg and Standard Ebooks. A link to any of them can be added too.
- `App/LibraryView.swift` is the library, `App/Covers.swift` finds each cover.
- `App/Names.swift` finds what a book writes with a capital; the brain says once which of it is someone, somewhere or something, and `App/Whisper.swift` tells you who when you touch them.
- `App/Ideas.swift`, `App/IdeaView.swift` and `App/NotebookView.swift` are what you think while reading a paper, and what to do about it.
- `App/Commonplace*.swift` is Highlights: every passage you mark, the threads between them, the cards you share. A plain copy is kept in the app's folder in Files.
- `Share/` is the button in the share sheet.

EB Garamond is by Georg Duffner and Octavio Pardo, Literata by TypeTogether (both OFL). Formulas are KaTeX (MIT). Article extraction is Mozilla's Readability (Apache 2.0). *Beyond Good and Evil* is the public-domain edition by Standard Ebooks.
