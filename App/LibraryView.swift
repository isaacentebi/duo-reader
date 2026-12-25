import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @Environment(Library.self) private var library
    @Environment(Desk.self) private var desk
    @Environment(\.horizontalSizeClass) private var width
    @State private var reader: Reader?
    @State private var choosing = false
    @State private var linking = false
    @State private var settings = false
    @State private var link = ""
    @Namespace private var shelf

    private func open(_ item: Item) { reader = Reader(library.item(item.id) ?? item, library: library) }

    private var books: [Item] { library.items.filter { ($0.kind == .book || $0.kind == .pdf) && $0.id != now?.id } }
    private var pieces: [Item] { library.items.filter { ($0.kind == .article || $0.kind == .paper) && $0.id != now?.id } }
    private var now: Item? { library.items.first { $0.opened != nil && $0.progress < 1 } ?? library.items.first }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                if width == .regular, geo.size.width > geo.size.height {
                    // Open like a book: what you're in the middle of on the left, everything else on the right.
                    HStack(spacing: 0) {
                        if let now { Now(item: now, big: true) { open(now) }.matchedTransitionSource(id: now.id, in: shelf).padding(44).frame(width: geo.size.width / 2).frame(maxHeight: .infinity) }
                        ScrollView { shelves.padding(.horizontal, 40).padding(.vertical, 36) }
                    }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 38) {
                            if let now { Now(item: now, big: false) { open(now) }.matchedTransitionSource(id: now.id, in: shelf) }
                            shelves
                        }
                        .padding(.horizontal, 24).padding(.vertical, 20)
                    }
                }
            }
            .ignoresSafeArea(.keyboard).scrollIndicators(.hidden)
            .background { Paper() }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu("Add", systemImage: "plus") {
                        Button("Book or PDF", systemImage: "book.closed") { choosing = true }
                        Button("Link", systemImage: "link") { link = ""; linking = true }
                    }
                    Button("Settings", systemImage: "person.crop.circle") { settings = true }
                }
            }
        }
        .foregroundStyle(desk.look.ink.color)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.epub, .pdf], allowsMultipleSelection: true) { r in
            for url in (try? r.get()) ?? [] { Task { await library.add(file: url) } }
        }
        .alert("Add a link", isPresented: $linking) {
            TextField("Article, Substack or arXiv link", text: $link).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Add") {
                let s = link.trimmingCharacters(in: .whitespaces)
                if let url = URL(string: s.contains("://") ? s : "https://\(s)") { Task { await library.add(link: url) } }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert(library.problem ?? "", isPresented: Binding { library.problem != nil } set: { if !$0 { library.problem = nil } }) {}
        .sheet(isPresented: $settings) { SettingsView() }
        .fullScreenCover(item: $reader) { reader in
            ReaderScreen(reader: reader).navigationTransition(.zoom(sourceID: reader.id, in: shelf))
        }
        .onAppear {
            // Come back to the page you left, like picking a book up again.
            guard reader == nil, let item = UserDefaults.standard.string(forKey: "reading").flatMap(library.item) else { return }
            var still = Transaction(); still.disablesAnimations = true
            withTransaction(still) { open(item) }
        }
        .onChange(of: library.arrived) { if let item = library.arrived { library.arrived = nil; open(item) } }
        .onOpenURL { url in if url.scheme == "folio", url.host() == "open" { (library.item(url.lastPathComponent) ?? now).map(open) } }
    }

    @ViewBuilder private var shelves: some View {
        VStack(alignment: .leading, spacing: 34) {
            ForEach(library.working, id: \.self) { name in
                HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Adding \(name)").lineLimit(1) }.font(.book(15)).foregroundStyle(desk.look.faint.color)
            }
            if !books.isEmpty {
                VStack(alignment: .leading, spacing: 16) {
                    Heading("Books")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 96, maximum: 130), spacing: 20, alignment: .bottom)], spacing: 24) {
                        ForEach(books) { item in
                            Button { open(item) } label: {
                                Cover(item: item)
                            }
                            .buttonStyle(.plain).matchedTransitionSource(id: item.id + "-", in: shelf)
                            .accessibilityLabel(item.title)
                            .contextMenu { remove(item) }
                        }
                    }
                }
            }
            if !pieces.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Heading("Articles and papers")
                    ForEach(pieces) { item in
                        Button { open(item) } label: { Piece(item: item) }.buttonStyle(.plain).contextMenu { remove(item) }
                        if item.id != pieces.last?.id { Rectangle().fill(desk.look.hair.color).frame(height: 0.5) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func remove(_ item: Item) -> some View {
        Button("Delete", systemImage: "trash", role: .destructive) { withAnimation { library.remove(item) } }
    }
}

private struct Heading: View {
    @Environment(Desk.self) private var desk
    let words: String
    init(_ words: String) { self.words = words }
    var body: some View { Text(words).font(.book(15)).italic().foregroundStyle(desk.look.faint.color) }
}

/// What you're in the middle of.
private struct Now: View {
    @Environment(Desk.self) private var desk
    let item: Item, big: Bool, open: () -> Void
    var body: some View {
        Button(action: open) {
            let words = VStack(alignment: .leading, spacing: 6) {
                Text(item.title).font(.book(big ? 32 : 25, .medium)).lineHeight(.multiple(factor: 1.12)).lineLimit(4).minimumScaleFactor(0.7)
                Text(item.byline).font(.book(big ? 17 : 15)).italic().foregroundStyle(desk.look.faint.color).lineLimit(2)
                if item.progress > 0 {
                    Text("\(item.chapter(at: item.place)) · \(Int(item.progress * 100))%").font(.book(14)).foregroundStyle(desk.look.faint.color).lineLimit(2).padding(.top, 8)
                    GeometryReader { g in
                        Capsule().fill(desk.look.hair.color).overlay(alignment: .leading) { Capsule().fill(desk.look.ink.color).frame(width: max(3, g.size.width * item.progress)) }
                    }.frame(height: 3).padding(.top, 2)
                }
            }
            if big {
                VStack(alignment: .leading, spacing: 26) { if item.cover != nil { Cover(item: item).frame(maxHeight: 380, alignment: .bottomLeading) }; words }.frame(maxWidth: 380, alignment: .leading)
            } else {
                HStack(alignment: .bottom, spacing: 20) { if item.cover != nil { Cover(item: item).frame(width: 118) }; words }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Continue \(item.title)")
    }
}

private struct Piece: View {
    @Environment(Desk.self) private var desk
    let item: Item
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(item.title).font(.book(18, .medium)).lineHeight(.multiple(factor: 1.2)).lineLimit(3).multilineTextAlignment(.leading)
            Text([item.byline, item.progress >= 1 ? "Finished" : item.progress > 0.01 ? "\(Int(item.progress * 100))%" : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.book(14)).foregroundStyle(desk.look.faint.color).lineLimit(1)
        }
        .padding(.vertical, 13).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
    }
}

/// A cover, printed in ink on the page. Things without one get a typeset cover.
struct Cover: View {
    @Environment(Desk.self) private var desk
    let item: Item
    @State private var image: UIImage?
    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: .fit).grayscale(1).contrast(1.05)
                    .blendMode(desk.look.night ? .normal : .multiply).opacity(desk.look.night ? 0.75 : 1)
            } else {
                Color.clear.aspectRatio(0.66, contentMode: .fit).overlay {
                    GeometryReader { g in
                        VStack(alignment: .leading, spacing: 0) {
                            Text(item.title).font(.book(g.size.width * 0.125, .medium)).lineHeight(.multiple(factor: 1.12)).lineLimit(7).minimumScaleFactor(0.6)
                            Spacer()
                            Text(item.byline).font(.book(g.size.width * 0.068)).italic().lineLimit(2)
                        }
                        .padding(g.size.width * 0.09).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .overlay { Rectangle().strokeBorder(desk.look.ink.color.opacity(0.3), lineWidth: 0.5) }
        .task(id: item.id) {
            guard let url = item.coverURL else { return }
            image = await UIImage(contentsOfFile: url.path(percentEncoded: false))?.byPreparingThumbnail(ofSize: CGSize(width: 700, height: 1050))
        }
    }
}
