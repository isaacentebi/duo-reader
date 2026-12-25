class FolioPreprocessor {
  run(args) {
    let page
    try { page = captureArticle() } catch (e) { page = { url: location.href, title: document.title } }
    args.completionFunction({ page: JSON.stringify(page) })
  }
}
var ExtensionPreprocessingJS = new FolioPreprocessor()
