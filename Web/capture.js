// Runs inside a web page and returns the article on it. Used by the share button in Safari (where it sees exactly what
// you see, subscriptions included) and by the app when it opens a link itself.
function captureArticle() {
  const meta = (...names) => { for (const n of names) { const c = document.querySelector(`meta[property="${n}"], meta[name="${n}"]`)?.content; if (c) return c } return '' }
  const tidy = s => (s ?? '').replace(/\s+/g, ' ').trim()
  let title, byline, html
  const paper = document.querySelector('article.ltx_document, .ltx_document')
  if (paper) {
    const p = paper.cloneNode(true)
    title = tidy(p.querySelector('.ltx_title_document')?.textContent)
    byline = tidy([...p.querySelectorAll('.ltx_personname')].map(n => { const c = n.cloneNode(true); c.querySelectorAll('.ltx_note, sup, br, .ltx_font_typewriter').forEach(x => x.remove()); return tidy(c.textContent) }).filter(Boolean).slice(0, 6).join(', ')).slice(0, 200)
    p.querySelectorAll('.ltx_title_document, .ltx_authors, .ltx_dates, nav, .ltx_page_footer, .ltx_pagination, button').forEach(x => x.remove())
    p.querySelectorAll('[src]').forEach(x => x.setAttribute('src', x.src))
    html = p.innerHTML
  } else {
    const a = new Readability(document.cloneNode(true), { keepClasses: false }).parse()
    if (!a) return { url: location.href, title: document.title }
    title = tidy(a.title); byline = tidy(a.byline); html = a.content
  }
  const box = new DOMParser().parseFromString(html, 'text/html'), images = []
  box.querySelectorAll('script, style, iframe, form, input, button, svg.icon').forEach(x => x.remove())
  box.querySelectorAll('img').forEach(img => {
    if (!/^https?:/.test(img.src)) return img.src.startsWith('data:') || img.remove()
    images.push(img.src)
    for (const k of ['srcset', 'sizes', 'loading', 'width', 'height', 'style']) img.removeAttribute(k)
    img.setAttribute('src', `img-${images.length - 1}`)
  })
  box.querySelectorAll('picture > source').forEach(x => x.remove())
  return {
    url: document.querySelector('link[rel="canonical"]')?.href || location.href, title, byline,
    site: tidy(meta('og:site_name')) || location.hostname.replace(/^www\./, ''),
    date: meta('article:published_time', 'citation_date', 'date').slice(0, 10),
    lang: document.documentElement.lang || 'en', paper: !!paper,
    html: new XMLSerializer().serializeToString(box.body).replace(/^<body[^>]*>|<\/body>$/g, ''), images,
  }
}
