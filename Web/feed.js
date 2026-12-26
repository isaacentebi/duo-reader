// Read the feed as a document. Never run a site's scripts in the reader.
function feed(source, url, known) {
  const parse = type => new DOMParser().parseFromString(source, type)
  const link = s => {
    if (!s) return
    try { const u = new URL(s, url); if (/^https?:$/.test(u.protocol)) return u.href } catch {}
  }
  const xml = parse('application/xml')
  if (!['rss', 'feed', 'RDF'].includes(xml.documentElement.localName)) {
    const doc = parse('text/html')
    // Paul Graham publishes a chronological list of essays. His RSS page points to abandoned copies.
    if (new URL(url).hostname.replace(/^www\./, '') === 'paulgraham.com' && url.endsWith('/articles.html'))
      return { posts: [...doc.querySelectorAll('main #subCategoryList li a')].map(a => ({ url: link(a.getAttribute('href')) })) }
    const alternate = doc.querySelector('link[rel~="alternate" i][type*="rss" i], link[rel~="alternate" i][type*="atom" i]')
    return { alternate: link(alternate?.getAttribute('href')) }
  }
  const text = n => n?.textContent.trim() || ''
  const site = text(xml.querySelector('channel > title, feed > title'))
  const seen = new Set(known)
  const entries = [...xml.querySelectorAll('item, entry')]
  const published = entry => Date.parse(text(entry.querySelector('published, pubDate, updated')))
  if (entries.every(e => Number.isFinite(published(e)))) entries.sort((a, b) => published(b) - published(a))
  const posts = entries.map(entry => {
    const get = name => [...entry.children].find(n => n.localName === name)
    const a = [...entry.children].find(n => n.localName === 'link' && (!n.hasAttribute('rel') || n.getAttribute('rel') === 'alternate'))
    const url = link(a?.getAttribute('href') || text(a) || text(get('guid')).match(/^https?:\/\/.+/)?.[0])
    if (!url || seen.has(url) || (!known && seen.size)) return { url }
    seen.add(url)
    const title = text(get('title')), byline = text(get('creator') || get('author')?.querySelector('name') || get('author'))
    const body = get('encoded') || get('content'), summary = get('description') || get('summary')
    const raw = body?.children.length ? body.innerHTML : text(body) || text(summary)
    const page = new DOMParser().parseFromString(raw, 'text/html')
    page.querySelectorAll('script, style, iframe, form, input, button, svg, source, .subscription-widget-wrap').forEach(x => x.remove())
    const words = text(page.body)
    const partial = !!page.querySelector('.paywall, .paywall-jump') || /subscribe to (keep |continue )?read|paid subscribers only|subscriber.only post|this post is for paid/i.test(words)
    const extract = !body || !text(body) || partial || /(?:…|\.{3}|read (?:more|the rest)|continue reading)[\s.→»]*$/i.test(words)
    const images = []
    for (const a of page.links) { try { a.href = new URL(a.getAttribute('href'), url).href } catch {} }
    for (const img of page.images) {
      const src = img.getAttribute('src')
      if (!src) continue
      try { images.push(new URL(src, url).href) } catch { continue }
      img.removeAttribute('srcset')
      img.src = 'img-' + (images.length - 1)
    }
    const html = new XMLSerializer().serializeToString(page.body).replace(/^<body[^>]*>|<\/body>$/g, '')
    const date = Number.isFinite(published(entry)) ? new Date(published(entry)).toISOString().slice(0, 10) : undefined
    return { url, title, byline, site, date, html, images, partial, extract }
  }).filter(p => p.url)
  return { posts }
}
