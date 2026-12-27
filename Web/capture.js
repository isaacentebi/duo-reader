// Runs inside a web page and returns the article on it. Used by the share button in Safari (where it sees exactly what
// you see, subscriptions included) and by the app when it opens a link itself.
function captureArticle() {
  const tidy = s => (s ?? '').replace(/\s+/g, ' ').trim(), plain = s => tidy(s).toLowerCase().replace(/[^\p{L}\p{N}]/gu, '')
  const meta = (...names) => { for (const n of names) { const c = document.querySelector(`meta[property="${n}" i], meta[name="${n}" i]`)?.content; if (tidy(c)) return tidy(c) } return '' }
  const metas = n => [...document.querySelectorAll(`meta[name="${n}" i]`)].map(m => tidy(m.content)).filter(Boolean)
  const host = location.hostname.replace(/^(www|m)\./, '')

  // What the page says about itself for search engines is usually its cleanest account.
  const facts = [...document.querySelectorAll('script[type="application/ld+json"]')].flatMap(s => { try { return [JSON.parse(s.textContent)].flat().flatMap(x => x?.['@graph'] ?? x) } catch { return [] } })
  const piece = facts.find(f => /article|posting|report/i.test([f?.['@type']].flat().join())) ?? {}
  const named = x => [x].flat().map(p => tidy(typeof p === 'string' ? p : p?.name)).filter(Boolean)

  // The name of the place, from the page's own mention of it or from the end of its title. "Essays | Aeon" is by Aeon.
  const ends = t => t.split(/\s+[|–—·•»:-]+\s+|\s+(?=\([^()]+\)$)/).map(s => tidy(s).replace(/^\((.*)\)$/, '$1')).filter(Boolean)
  const local = s => { const h = plain(host); return !!plain(s) && !/^by\s/i.test(s) && (h.includes(plain(s)) || tidy(s).toLowerCase().split(/\W+/).some(w => w.length > 3 && h.includes(w))) }
  let site = (meta('og:site_name') || named(piece.publisher).find(local) || ends(document.title).slice(1).reverse().find(local) || named(piece.publisher)[0] || host).replace(/\p{Lu}{5,}/gu, w => w[0] + w.slice(1).toLowerCase())
  const [, place, keeper] = site.match(/^(.+) by (\p{Lu}.+)$/u) ?? []
  if (place) site = place

  // A title is the title: no name of the site, no "by So-and-so" on the end.
  const clean = t => {
    let bits = ends(tidy(t)), author = ''
    const furniture = s => (plain(site).length > 3 && plain(s).includes(plain(site))) || /^(by\s.*|blog archives?|archives?|home)$/i.test(s) || local(s)
    while (bits.length > 1 && furniture(bits.at(-1))) t = tidy(t).slice(0, tidy(t).lastIndexOf(bits.pop())).replace(/[\s|–—·•»:(-]+$/, '')
    while (bits.length > 1 && furniture(bits[0])) { const first = bits.shift(); if (plain(host).startsWith(plain(first)) && / /.test(first)) author = first; t = t.slice(t.indexOf(bits[0])) }
    return { title: tidy(t), author }
  }

  // A byline is names: no "by", dates, reading times or counts.
  const month = 'jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec', people = list => {
    const names = list.map(s => tidy(s).replace(/^((written|posted|published|words|story|text|essay)\s+)?by[:\s]+/i, '')
      .replace(new RegExp(`\\s*[·|•,(-]?\\s*(\\d{1,2}(st|nd|rd|th)?\\s+(${month})|(${month})[a-z]*\\.?\\s+\\d|\\d{4}-|\\d+\\s*min|on\\s+(${month})|\\|).*$`, 'i'), '')
      .replace(/^([\p{L}'’-]+), ([\p{L}'’. -]+)$/u, '$2 $1').replace(/[,·|]+$/, ''))
      .map(tidy).filter(s => s && s.length < 120 && !/^https?:|^(posted|published|updated)( on)?$|^(on|by|admin|administrator|editors?|staff|authors?|guest|anonymous)$|^(contributors to|about) /i.test(s) && plain(s) !== plain(site) && plain(s) !== plain(host))
    return [...new Set(names)].slice(0, 6).join(', ')
  }

  // Printed quotation marks, the way a cover would have them.
  const curl = s => s.replace(/(^|[\s(\[—–-])"/g, '$1“').replace(/"/g, '”').replace(/(^|[\s(\[—–“-])'/g, '$1‘').replace(/'/g, '’')

  const said = clean(document.title), canonical = document.querySelector('link[rel="canonical"]')?.href || location.href
  const when = piece.datePublished || meta('article:published_time', 'citation_publication_date', 'citation_date', 'dcterms.issued', 'date') || document.querySelector('article time[datetime], time[datetime]')?.dateTime || ''
  const date = /^\d{4}-\d\d-\d\d/.test(when) ? when.slice(0, 10) : isNaN(new Date(when)) || !when ? '' : new Date(when).toISOString().slice(0, 10)
  if (/^(404\b|(error 404|page|sorry).*\b(not found|doesn.t exist)|not found$)/i.test(said.title) || /^(404|page not found)$/i.test(tidy(document.querySelector('h1')?.textContent))) return { url: location.href, title: said.title, missing: true }

  let title, byline, html, lost = 0
  const paper = document.querySelector('article.ltx_document, .ltx_document')
  if (paper) {
    const p = paper.cloneNode(true)
    title = tidy(p.querySelector('.ltx_title_document')?.textContent)
    byline = tidy([...p.querySelectorAll('.ltx_personname')].map(n => { const c = n.cloneNode(true); c.querySelectorAll('.ltx_note, sup, br, .ltx_font_typewriter').forEach(x => x.remove()); return tidy(c.textContent) }).filter(Boolean).slice(0, 6).join(', ')).slice(0, 200)
    p.querySelectorAll('.ltx_title_document, .ltx_authors, .ltx_dates, nav, .ltx_page_footer, .ltx_pagination, button').forEach(x => x.remove())
    // What arXiv couldn't make anything of: pictures with nothing in them, and commands it didn't know.
    const gone = p.querySelectorAll('.ltx_missing_image').length
    lost = gone / Math.max(1, gone + p.querySelectorAll('img').length)
    p.querySelectorAll('.ltx_missing_image, .ltx_ERROR').forEach(x => x.remove())
    // Between the title and the abstract there's only what's left of the first page's furniture, unless it's a picture.
    const abstract = p.querySelector('.ltx_abstract') ?? [...p.querySelectorAll('p, h6, div')].slice(0, 80).find(x => /^\W*abstract\W*$/i.test(tidy(x.textContent)))
    if (abstract) for (let at = abstract; at !== p; at = at.parentElement) for (let x = at.previousElementSibling, was; x; x = was) { was = x.previousElementSibling; if (!x.querySelector('img, svg, figure')) x.remove() }
    p.querySelectorAll('[src]').forEach(x => x.setAttribute('src', x.src))
    html = p.innerHTML
  } else {
    const page = document.cloneNode(true)
    // Some places say exactly where the words are, and wrap them in so much else that it's best to take them at their word.
    const words = (document.querySelector('#postContent') ?? document.querySelector('#aueditable:has(#main-text)'))?.cloneNode(true)
    words?.querySelectorAll('#pubinfo, #toc, #academic-tools, #other-internet-resources, #related-entries, h1, nav').forEach(x => x.remove())
    words?.querySelectorAll('[src]').forEach(x => x.setAttribute('src', x.src)); words?.querySelectorAll('a[href]').forEach(x => x.setAttribute('href', x.href))
    page.querySelectorAll('[id*="cookie" i], [class*="cookie" i], [id*="consent" i], [class*="consent" i], [id*="onetrust" i], [aria-modal="true"], [role="dialog"]').forEach(x => { if (!x.matches('html, body, main, article') && !x.querySelector('article, main')) x.remove() })
    const a = new Readability(page, { keepClasses: false }).parse()
    if (!a) return { url: location.href, title: said.title }
    const told = clean(meta('og:title') || piece.headline || a.title), first = clean(a.title)
    title = told.title.length > 3 && !local(told.title) ? told.title : first.title
    byline = people(named(piece.author)) || people(metas('citation_author')) || people(metas('author')) || people([a.byline]) || people([document.querySelector('[rel="author"], .author.vcard a, .byline a')?.textContent]) || people([keeper ?? '']) || people([ends(document.title).at(-1)].filter(s => /^by\s/i.test(s ?? ''))) || said.author || { 'paulgraham.com': 'Paul Graham' }[host] || ''
    html = words?.innerHTML ?? a.content
  }
  const box = new DOMParser().parseFromString(html, 'text/html'), images = []
  box.querySelectorAll('script, style, iframe, form, input, button, svg.icon').forEach(x => x.remove())
  box.querySelectorAll('a svg, button svg, svg[aria-hidden="true"]').forEach(x => x.remove())
  // Whatever is stranded above the first real paragraph: the title again, the date, reading times, share buttons.
  if (!paper) {
    const crumb = new RegExp(`^(\\d+ min(ute)?s? read|\\d+|[^\\p{L}\\p{N}]+|home|comments?|listen|share|save|print|read later|follow|subscribe|sign up|log (in|out)|facebook|twitter|x|bluesky|threads|linkedin|reddit|ycombinator|hacker news|whatsapp|pinterest|e-?mail|copied!?|copy( link)?|by|\\d{4}-\\d\\d-\\d\\d|(${month})[a-z]*\\.? \\d{1,2}, \\d{4}|\\d{1,2} (${month})[a-z]*\\.? \\d{4})$`, 'iu')
    const known = [title, ...byline.split(', ')].map(plain)
    const again = box.querySelector('h1, h2'); if (again && plain(again.textContent).replace(/\d+$/, '') === plain(title)) again.remove()
    for (const x of [...box.body.querySelectorAll('*')].filter(x => !x.children.length && tidy(x.textContent)).slice(0, 60)) {
      const t = tidy(x.textContent)
      if (tidy((x.closest('p, li, blockquote, h1, h2, h3') ?? x).textContent).length > 140) break
      if (!crumb.test(t) && !known.includes(plain(t))) continue
      let gone = x
      while (gone.parentElement && gone.parentElement !== box.body && !tidy(gone.parentElement.textContent.replace(gone.textContent, '')) && !gone.parentElement.querySelector('img, figure')) gone = gone.parentElement
      gone.remove()
    }
  }
  // Plenty of places write a heading as a line in bold.
  if (!paper) box.querySelectorAll('p').forEach(p => {
    const t = tidy(p.textContent), b = p.children.length === 1 && p.querySelector(':scope > b, :scope > strong')
    if (!b || tidy(b.textContent) !== t || t.length > 90 || /[.,;:]$/.test(t) || !/\p{L}/u.test(t)) return
    const h = box.createElement('h3'); h.textContent = t; p.replaceWith(h)
  })
  box.querySelectorAll('img').forEach(img => {
    if (!/^https?:/.test(img.src)) return img.src.startsWith('data:') || img.remove()
    images.push(img.src)
    for (const k of ['srcset', 'sizes', 'loading', 'width', 'height', 'style']) img.removeAttribute(k)
    img.setAttribute('src', `img-${images.length - 1}`)
  })
  box.querySelectorAll('picture > source').forEach(x => x.remove())
  // A page of links and buttons isn't an article.
  if (tidy(box.body.textContent).length < 250 && !images.length) return { url: location.href, title: said.title }
  return {
    partial: !!document.querySelector('.paywall, .paywall-jump, [data-testid="paywall"]') || /subscribe to (keep |continue )?read|this post is for paid subscribers/i.test(document.body.innerText),
    url: canonical, title: curl(title), byline: curl(byline), site: paper && /arxiv/.test(host) ? 'arXiv' : curl(site), date,
    lang: document.documentElement.lang || 'en', paper: !!paper, lost,
    html: new XMLSerializer().serializeToString(box.body).replace(/^<body[^>]*>|<\/body>$/g, ''), images,
  }
}
