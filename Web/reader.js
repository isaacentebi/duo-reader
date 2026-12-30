// The page engine. A book is a list of sections (chapters). Each is laid out in columns, one column per page, and the
// chapters lie side by side in one long strip that the iPhone itself scrolls, a screen at a time. Places are (section, character offset), so they survive any change of layout.
const F = {}
const root = document.documentElement
const stage = document.getElementById('stage')
const post = (type, data = {}) => webkit.messageHandlers.folio.postMessage({ type, ...data })
const frame = () => new Promise(r => requestAnimationFrame(() => r()))

let book = null           // { base, spine: [href], web, lang }
let up = 1                // pages side by side
let justify = true
let here = { section: 0, col: 0, offset: 0 }
let marks = []
const live = new Map()    // section index -> laid-out section

// ---------- loading ----------

// Old blogs and scanned books are full of addresses that aren't addresses. Those lead nowhere.
const address = (href, base) => { try { return new URL(href, base).href } catch { return '' } }

async function parse(i) {
  const url = new URL(book.spine[i], new URL(book.base, location.href))
  const text = await fetch(url).then(r => r.text(), () => '')      // a chapter that isn't in the file is an empty one
  let doc = new DOMParser().parseFromString(text, 'application/xhtml+xml')
  if (doc.querySelector('parsererror') || !doc.body) doc = new DOMParser().parseFromString(text, 'text/html')

  const css = []
  for (const el of doc.querySelectorAll('link[rel~="stylesheet"], style')) {
    if (el.localName === 'style') css.push(scope(el.textContent, url, i))
    else {
      const href = address(el.getAttribute('href'), url)
      if (!href) continue
      try { css.push(scope(await (await fetch(href)).text(), href, i)) } catch {}
    }
  }
  const body = doc.body ?? doc.documentElement
  // A picture that never came leaves no hole behind.
  for (const pic of body.querySelectorAll('img[src="missing"], img[src$=".html"]')) pic.remove()
  // Many books wrap their cover in an SVG. It's just a picture.
  for (const pic of body.querySelectorAll('svg image')) {
    const svg = pic.closest('svg'), img = doc.createElementNS('http://www.w3.org/1999/xhtml', 'img')
    if (svg.querySelectorAll('image, text, path').length > 1) continue
    img.setAttribute('src', address(pic.getAttribute('href') ?? pic.getAttribute('xlink:href'), url))
    svg.replaceWith(img)
  }
  // "[1]" on the web is a raised 1 in a book, and it belongs to the end of the sentence, not a line of its own.
  if (book.web) for (const p of body.querySelectorAll('p')) if (p.textContent.trim() === '[' && p.nextElementSibling?.localName === 'p') { p.nextElementSibling.prepend('['); p.remove() }
  if (book.web) for (const n of body.querySelectorAll('a[href*="#"]')) {
    if (!/^\W*(\d{1,3}|[*†‡a-z])\W*$/.test(n.textContent)) continue
    const l = n.previousSibling, r = n.nextSibling
    if (l?.nodeType !== 3 || r?.nodeType !== 3 || !/\[\s*$/.test(l.data) || !/^\s*\]/.test(r.data)) continue
    l.data = l.data.replace(/\s*\[\s*$/, ''); r.data = r.data.replace(/^\s*\]/, '')
    const p = n.closest('p'), before = p?.previousElementSibling
    if (p && before?.localName === 'p' && p.textContent.trim() === n.textContent.trim()) { if (before.lastChild?.nodeType === 3) before.lastChild.data = before.lastChild.data.trimEnd(); before.append(n); p.remove() }
  }
  // Paragraphs are separated in the text as well as on the page, so nothing downstream runs them together.
  for (const el of body.querySelectorAll('p, li, h1, h2, h3, h4, h5, h6, div, section, blockquote, figure, figcaption, tr, td, th, dt, dd, pre, header')) if (el.nextSibling?.nodeType !== 3 && el.parentElement.localName !== 'math') el.after('\n')
  let before = ' '
  const typed = book.web || !/[“”]/.test(body.textContent)
  for (const { node } of walk(body).nodes) {
    if (node.parentElement.closest('pre, code, math')) { before = 'x'; continue }
    node.data = node.data.trim() ? node.data.replace(/[ \t\r\n\u00a0]{2,}|[\t\r\n]/g, ' ') : '\n'
    // The web, and plenty of ebooks, type straight quotes. Print doesn't.
    if (typed) node.data = node.data.replace(/["']/g, (q, i, all) => {
      const opens = /[\s([{—–“‘]/.test(i ? all[i - 1] : before) && !(q === "'" && /\d/.test(all[i + 1] ?? ''))
      return q === '"' ? (opens ? '“' : '”') : opens ? '‘' : '’'
    })
    before = node.data.at(-1) ?? before
  }
  if (book.paper) for (const a of body.querySelectorAll('math:not([alttext]) annotation[encoding="application/x-tex"]')) a.closest('math').setAttribute('alttext', a.textContent)
  for (const el of body.querySelectorAll('script, style, link, iframe, object, embed, form, input, button, noscript, annotation, annotation-xml')) el.remove()
  for (const el of body.querySelectorAll('*')) {
    for (const a of [...el.attributes]) {
      if (a.name.startsWith('on') || a.name === 'srcset') el.removeAttribute(a.name)
      else if (a.localName === 'src' || (a.localName === 'href' && el.localName === 'image')) a.value = address(a.value, url)
    }
    if (el.id) { el.setAttribute('data-id', el.id); el.removeAttribute('id') }
    if (el.localName === 'a' && el.hasAttribute('href')) {
      el.setAttribute('href', address(el.getAttribute('href'), url))
      if (!el.getAttribute('href')) el.removeAttribute('href')
      if (/noteref/.test(el.getAttribute('epub:type') ?? '') || el.getAttribute('role') === 'doc-noteref' || (el.hash && /^\W*(\d{1,3}|[*†‡a-z])\W*$/.test(el.textContent) && !(el.matches('.ltx_ref') && !el.closest('.ltx_cite')))) el.setAttribute('data-note', '')
      // A reference by name opens the same slip, but it's part of the sentence and set like it.
      else if (el.closest('.ltx_cite') && el.hash) el.setAttribute('data-cite', '')
    }
    if (el.style?.length) for (const p of ['color', 'background', 'background-color', 'font-family', 'line-height', 'width', 'height', 'position']) el.style.removeProperty(p)
  }
  return { body, css, lang: doc.documentElement.getAttribute('lang') || doc.documentElement.getAttribute('xml:lang') || book.lang || 'en' }
}

function scope(css, url, i) {
  css = css
    .replace(/\/\*[\s\S]*?\*\//g, '')
    .replace(/@(charset|import|namespace)[^;]*;/g, '')
    .replace(/@(font-face|page)[^{]*\{[^}]*\}/g, '')
    .replace(/url\(\s*(['"]?)(.*?)\1\s*\)/g, (_, q, u) => `url("${address(u, url)}")`)
    .replace(/(font-size\s*:\s*)([\d.]+)(px|pt)/g, (_, p, n, unit) => `${p}${n / (unit === 'px' ? 16 : 12)}em`)
    .replace(/(page-)?break-(before|after|inside)\s*:[^;}]*/g, '')      // paginate() decides
    .replace(/text-align\s*:\s*(justify|left|start)/g, 'text-align: inherit')
    .replace(/(^|[},\s])(html|body|:root)(?=[\s,{.:>])/g, '$1:scope')
  return `@namespace epub "http://www.idpf.org/2007/ops";\n@layer pub { @scope ([data-section="${i}"] > .flow) {\n${css}\n} }`
}

// Every text node with the number of characters before it.
function walk(el) {
  const nodes = [], w = document.createTreeWalker(el, NodeFilter.SHOW_TEXT)
  let n = 0
  while (w.nextNode()) { nodes.push({ node: w.currentNode, at: n }); n += w.currentNode.length }
  return { nodes, length: n }
}

const words = s => s.nodes.map(n => n.node.data).join('')

// Setting a chapter takes a tenth of a second or so. When it's only being got ready, it's done a few milliseconds at a
// time, so a finger always comes first. Asking for it in earnest makes it hurry.
const hurry = new Set()
const ready = new Map()   // chapters that are set and can be shown this instant
async function section(i, calm = false) {
  if (!calm) hurry.add(i)
  if (live.has(i)) return live.get(i)
  const made = (async () => {
    const { body, css, lang } = await parse(i)
    const el = document.createElement('div')
    el.className = 'section'
    el.dataset.section = i
    const flow = document.createElement('div')
    flow.className = `flow ${book.web ? 'web' : 'book'} ${body.getAttribute('class') ?? ''}`
    flow.lang = lang
    for (const c of css) { const s = document.createElement('style'); s.textContent = c; el.append(s) }
    const clean = document.createDocumentFragment()
    clean.append(...[...body.childNodes].map(n => document.importNode(n, true)))
    const under = document.createElement('div')
    under.className = 'under'
    el.append(under, flow)
    stage.append(el)
    const s = { i, el, flow, under, clean, lang }
    await compose(s)
    if (live.get(i) === made) ready.set(i, s)
    return s
  })()
  live.set(i, made)
  return made
}

// Only papers need the extra faces. Share one style sheet between all the formulas.
let maths
function loadMath() {
  if (maths) return maths
  const script = document.createElement('script'), css = document.createElement('link')
  script.src = '/katex/katex.min.js'
  css.rel = 'stylesheet'; css.href = '/katex/katex.min.css'
  const loaded = el => new Promise((resolve, reject) => {
    el.onload = resolve; el.onerror = reject; document.head.append(el)
  })
  // Nothing is measured until its faces are here, or every line with a formula in it comes out too long.
  return maths = Promise.all([loaded(script), loaded(css).then(() => Promise.all([...document.fonts].filter(f => f.family.includes('KaTeX')).map(f => f.load().catch(() => {}))))]).then(() => {
    const sheet = new CSSStyleSheet()
    sheet.replaceSync([...css.sheet.cssRules].filter(r => r.type !== CSSRule.FONT_FACE_RULE).map(r => r.cssText).join('\n') + `
      .katex { font-size: 1em; }
      .katex-display, .katex-display > .katex, .katex-display > .katex > .katex-html { display: inline; white-space: normal; margin: 0; }
      .katex .base { white-space: nowrap; }
    `)
    return sheet
  }).catch(() => null)
}

// The ink lives in a shadow tree. The original letters stay exactly where search, notes and the page map expect.
async function equations(flow) {
  const sheet = await loadMath(), made = new Map()
  if (!sheet) return
  for (const math of flow.querySelectorAll('math[alttext]')) {
    const tex = math.getAttribute('alttext').trim()
    if (!tex) continue
    const displayMode = math.getAttribute('display') === 'block' || !!math.closest('.ltx_eqn_table')
    const host = document.createElement('span'), key = displayMode + tex
    let face = made.get(key)?.cloneNode(true)
    if (!face) {
      face = document.createElement('span')
      // Plain TeX turns up in older papers. These names have modern equivalents.
      const macros = { '\\mbox': '\\text', '\\tenrm': '\\rm', '\\eqalign': '\\begin{aligned}#1\\end{aligned}' }
      try { katex.render(tex.replaceAll('\\lx@sectionsign', '\\S'), face, { displayMode, macros, output: 'html', strict: 'ignore' }) }
      catch { continue }
      made.set(key, face)
    }
    host.className = displayMode ? 'tex display' : 'tex'
    host.setAttribute('aria-label', tex)
    const shadow = host.attachShadow({ mode: 'open' })
    shadow.adoptedStyleSheets = [sheet]
    shadow.append(face)
    math.before(host); host.append(math)
  }
}

// Words with their formulas as you'd read them out, for showing and for asking about.
function reading(s, start, end) {
  const raw = words(s)
  if (!book.paper) return raw.slice(start, end)
  let text = '', from = start
  for (let i = nodeIndex(s, start); i < s.nodes.length; i++) {
    const { node, at } = s.nodes[i]
    if (at >= end) break
    if (at + node.length <= from) continue
    const math = node.parentElement.closest('math[alttext]')
    if (!math) continue
    const a = s.starts.get(walk(math).nodes[0].node)
    text += raw.slice(from, Math.max(from, a)) + said(math)
    from = a + math.textContent.length
  }
  return text + raw.slice(from, end)
}

// Everything is worked out on a hidden copy and swapped in whole, so a half-set page is never seen.
async function compose(was) {
  const flow = was.flow.cloneNode(false), s = { ...was, flow }
  flow.style.cssText = ''
  flow.classList.remove('whole')
  flow.classList.add('draft')
  // A paper can have thousands of MathML nodes. Keep only one copy while reading.
  if (!book.paper) flow.append(s.clean.cloneNode(true))
  else if (s.clean.hasChildNodes()) flow.append(s.clean)
  else flow.append(...(await parse(s.i)).body.childNodes)
  if (book.paper) {
    flow.setAttribute('data-paper', '')
    for (const cite of flow.querySelectorAll('.ltx_cite')) {
      if (!/^[\d\s,;–‒−—[\]-]+$/.test(cite.textContent)) continue
      cite.classList.add('numbers')
      if (!/^\s*\d+\s*$/.test(cite.textContent)) continue
      cite.classList.add('single')
      const left = cite.previousSibling
      if (left?.nodeType === 3 && /\s$/.test(left.data)) {
        const gap = document.createElement('span')
        gap.hidden = true
        cite.before(gap)
        gap.append(left.splitText(left.data.trimEnd().length))
      }
    }
    // A command arXiv didn't know, printed in front of the words it was for. Hidden, so every place in the text stays what it was.
    for (const { node } of walk(flow).nodes) {
      const command = node.parentElement.closest('td, th') && node.data.match(/^\\[a-z]{4,}/i)?.[0]
      if (!command) continue
      const gone = document.createElement('span')
      gone.hidden = true
      node.before(gone); node.splitText(command.length); gone.append(node)
    }
    if (flow.querySelector('math')) await equations(flow)
  }
  s.el.append(flow)
  const breathe = breather(s.i)
  open(s)
  Object.assign(s, walk(flow))
  if (book.paper) flow.classList.add('measuring')
  else {
    unroll(s)
    await breathe()
    fit(s)
  }
  // Pictures change the layout when they arrive; wait for them so page counts are true.
  // For papers the dimensions suffice. Decoding every chart at full size costs hundreds of MB in an appendix.
  const pictures = [...flow.querySelectorAll('img')].map(m => {
    if (!book.paper) return m.decode().catch(() => {})
    if (!m.complete) return new Promise(done => { m.onload = m.onerror = done })
  })
  await Promise.race([Promise.all(pictures), new Promise(r => setTimeout(r, 1200))])
  if (book.paper) await document.fonts.ready
  overhang(s)
  await breathe()
  flow.classList.add('measuring')
  shrink(s)
  if (book.paper) squeeze(s)
  if (justify) await typeset(s)
  if (!book.paper) {
    await breathe()
    grid(s)
    await breathe()
    paginate(s)
  }
  await breathe()
  flow.classList.remove('measuring')
  Object.assign(s, walk(flow))
  s.seen = s.nodes.filter(n => n.node.data.trim())
  s.starts = new Map(s.nodes.map(n => [n.node, n.at]))
  s.hyphens = [...flow.querySelectorAll('.l.hy')].map(line => { const n = walk(line).nodes.at(-1)?.node; return { line, at: (s.starts.get(n) ?? 0) + (n?.length ?? 0) } })
  s.cols = Math.max(1, Math.min(printed(s), Math.round((flow.scrollWidth + gap()) / stride())))
  flow.style.setProperty('--n', screens(s) * up)
  flow.classList.add('whole')
  was.flow.remove()
  flow.classList.remove('draft')
  Object.assign(was, s)
}

// How many pages have something on them. Space left over at the end of a chapter can spill on to one more, which isn't a page.
function printed(s) {
  const left = s.flow.getBoundingClientRect().left, r = document.createRange(), ends = []
  for (const { node } of s.nodes.filter(n => n.node.data.trim()).slice(-4)) { r.selectNodeContents(node); ends.push(...r.getClientRects()) }
  for (const el of [...s.flow.querySelectorAll('img, svg, hr, table, figure, math')].slice(-4)) ends.push(...(book.paper && el.closest('.tex') || el).getClientRects())
  return 1 + Math.max(0, ...ends.filter(b => b.width && b.height).map(b => Math.floor((b.left - left + 2) / stride())))
}

// How a chapter begins: its title stands lower on the page, and its first words are set in small capitals.
function open(s) {
  if (book.web && s.i) return         // only a part of it
  let head = s.flow.querySelector('h1, h2, h3, h4, h5, h6, hgroup')
  if (!head || head.closest('table')) return
  head = head.closest('hgroup') ?? head
  const before = document.createRange()
  before.setStart(s.flow, 0); before.setEndBefore(head)
  if (before.toString().trim()) return
  head.classList.add('opening')
  const p = [...s.flow.querySelectorAll('p')].find(p => head.compareDocumentPosition(p) & 4 && !head.contains(p) && !p.closest('blockquote, li, figure, table, header, .ltx_abstract, .ltx_authors') && !p.classList.contains('byline'))
  if (!p || p.textContent.trim().length < 160) return
  p.classList.add('lead')
  const first = walk(p).nodes.find(n => n.node.data.trim())?.node
  if (!first || !root.classList.contains('complete') || first.parentElement !== p) return
  const text = first.data, all = text.match(/^\s*[^\s]+(?:\s+[^\s,;:.!?—]+){0,4}/)?.[0]
  // As many whole words as make about half a line; more would leave the line nowhere to give.
  let phrase = all
  while (phrase?.trim().length > 20 && /\S\s+\S/.test(phrase.trim())) phrase = phrase.replace(/\s+\S+$/, '')
  if (!phrase || phrase.length > 24) return
  const caps = document.createElement('span')
  caps.className = 'caps'
  first.splitText(phrase.length)
  first.before(caps); caps.append(first)
  // In a book, justified, with room for it: a capital three lines deep.
  if (book.web || !justify || !/^\p{Lu}/u.test(first.data) || p.textContent.trim().length < 190) return
  const drop = document.createElement('span')
  drop.className = 'drop'
  first.splitText(1)
  caps.before(drop); drop.append(first)
  p.classList.add('initial')
}

// Some books are one enormous table: a number on the left, the text on the right. Those are set as text, with the numbers
// hung in the margin of the column. Any other table longer than two pages keeps its columns and runs on from page to page.
function unroll(s) {
  const tables = [...s.flow.querySelectorAll('table')].filter(t => !t.parentElement.closest('table')), long = 1.8 * parseFloat(root.style.getPropertyValue('--h'))
  if (!tables.length) return
  s.flow.classList.add('measuring')
  for (const t of tables.filter(t => t.getBoundingClientRect().height > long)) {
    const rows = [...t.rows], wide = Math.max(...rows.map(r => r.cells.length)), full = rows.filter(r => r.cells.length === wide), widths = [...full[0].cells].map(c => c.getBoundingClientRect().width)
    t.classList.add('laid')
    if (wide === 1 || (wide === 2 && full.every(r => r.cells[0].textContent.trim().length < 16))) {
      if (wide === 2) for (const row of full) row.cells[0].classList.add('tag')
      const em = parseFloat(getComputedStyle(t).fontSize)
      t.style.setProperty('--tag', wide === 1 ? '0' : `${Math.max(...full.map(row => row.cells[0].getBoundingClientRect().width)) / em + .7}em`)
    } else { t.classList.add('ruled'); t.style.setProperty('--cols', widths.map(w => `${Math.round(w)}fr`).join(' ')) }
  }
  s.flow.classList.remove('measuring')
}
const before = el => { let b = el.previousElementSibling; while (b?.classList.contains('tag')) b = b.previousElementSibling; return b }
const boxes = /^(block|flex|grid|list-item|table)$/
const named = el => el.classList.contains('laid') ? 'div' : el.parentElement?.closest('.laid.ruled') && el.localName === 'tr' ? 'table' : el.localName

// Publishers size body text differently. Scale each section so its main text is exactly the size the reader chose.
function fit(s) {
  const base = parseFloat(getComputedStyle(s.flow).fontSize), sizes = new Map()
  for (const { node } of s.nodes.slice(0, 1500)) {
    if (node.length < 40) continue
    const px = parseFloat(getComputedStyle(node.parentElement).fontSize)
    sizes.set(px, (sizes.get(px) ?? 0) + node.length)
  }
  const main = [...sizes].sort((a, b) => b[1] - a[1])[0]?.[0]
  if (main) s.flow.style.setProperty('--fit', base / main)
}

// Letters (and formulas more so) reach past their line's height. Columns must allow for it or they drop their last
// line; half a line of slack is plenty and too little for an extra one to sneak in.
function overhang(s) {
  const t = document.createElement('span')
  t.textContent = 'x'; s.flow.append(t)
  s.over = Math.max(0, t.getBoundingClientRect().height - parseFloat(root.style.getPropertyValue('--line')))
  t.remove()
  s.flow.style.height = 'calc(var(--h) + .55 * var(--line))'
}

// Formulas, tables and figures bigger than the page are scaled down to fit it.
function shrink(s) {
  const width = s.flow.clientWidth, page = parseFloat(root.style.getPropertyValue('--h')), L = parseFloat(root.style.getPropertyValue('--line'))
  const fit = (el, limit, long) => {
    // A figure that opens a section shares the page with its heading.
    const height = /^h[1-6]$/.test(el.previousElementSibling?.localName) ? page - 4 * L : page
    // Shrinking rewraps whatever text is inside, so it can take a second look to land.
    for (let k = 0, zoom = 1; k < 4 && zoom > limit; k++) {
      const b = el.getBoundingClientRect(), z = Math.min(1, width / Math.max(k ? 0 : el.scrollWidth ?? 0, b.width), long ? 1 : height / b.height)
      if (z > .998) break
      el.style.zoom = zoom = Math.max(limit, zoom * z)
    }
  }
  for (const el of s.flow.querySelectorAll('table, math[display="block"], svg')) {
    if (el.classList.contains('laid') || el.parentElement.closest('table:not(.laid), svg')) continue
    if (book.paper && (el.closest('.tex') || el.matches('.ltx_eqn_table'))) continue       // squeeze() sees to those
    const data = book.paper && el.localName === 'table' && !el.matches('.ltx_eqn_table')
    if (data) for (const c of el.querySelectorAll('td, th')) if (c.textContent.trim().length < 13) c.style.whiteSpace = 'nowrap'
    fit(el, data ? .42 : book.paper && el.matches('.ltx_eqn_table, math') ? .88 : .4, data)
    // A long table is read down its columns. It keeps its size and goes on over the page.
    if (data && el.getBoundingClientRect().height > page * .8) for (let up = el; up !== s.flow; up = up.parentElement) up.classList.add('long')
  }
  // Verse and code keep their own lines if the type can shrink a little to fit them.
  for (const el of s.flow.querySelectorAll('pre')) {
    el.style.whiteSpace = 'pre'
    const z = width / el.scrollWidth
    if (z < .66) el.style.whiteSpace = ''
    else if (z < 1) el.style.fontSize = `${.84 * z * .99}em`
  }
  for (const el of s.flow.querySelectorAll('figure')) if (!el.parentElement.closest('figure') && !el.classList.contains('long') && !(book.paper && el.querySelector('.ltx_flex_cell table, .ltx_float_algorithm'))) fit(el, .5)
}

// A formula breaks where TeX would let it, but the longest piece of it may still be wider than the page. One on a line of its own
// is made smaller until that fits. One in a sentence runs on to the next line like the words round it.
function squeeze(s) {
  const rooms = new Map(), wide = []
  const room = el => {
    let box = el.parentElement
    while (box !== s.flow && !boxes.test(getComputedStyle(box).display)) box = box.parentElement
    if (!rooms.has(box)) { const c = getComputedStyle(box); rooms.set(box, box.clientWidth - parseFloat(c.paddingLeft) - parseFloat(c.paddingRight) - 2) }
    return rooms.get(box)
  }
  for (const el of s.flow.querySelectorAll('.tex')) {
    if (el.closest('table:not(.ltx_eqn_table)')) continue       // a table is made to fit whole
    const pieces = [...el.shadowRoot.querySelectorAll('.base')].map(b => b.getBoundingClientRect().width), most = Math.max(0, ...pieces), width = room(el)
    const runs = !el.classList.contains('display') && pieces.reduce((a, b) => a + b, 0) > width
    if (runs || most > width) wide.push([el, runs, width / most])
  }
  for (const [el, runs, fit] of wide) {
    if (runs) el.classList.add('runs')
    if (fit < 1) el.style.fontSize = `${.91 * fit}em`
  }
}

// Every line in the book sits on one grid, so lines on facing pages (and through the paper) meet, as in a printed book.
function grid(s) {
  const L = parseFloat(root.style.getPropertyValue('--line')), up = v => Math.ceil(v / L - .02) * L, near = v => Math.min(2, Math.round(v / L)) * L
  const body = parseFloat(getComputedStyle(s.flow).fontSize), jobs = []
  const tallPage = parseFloat(root.style.getPropertyValue('--h')) > 17 * L
  let below = book.web && s.i > 0          // right under a heading, whose own space is the only space there is, or at the head of a page
  const visit = el => {
    const c = getComputedStyle(el)
    if (c.display === 'none' || c.float !== 'none' || c.position === 'absolute') return
    const top = parseFloat(c.marginTop) || 0, bottom = parseFloat(c.marginBottom) || 0, kids = [...el.children]
    const wraps = kids.some(k => !k.classList.contains('l') && boxes.test(getComputedStyle(k).display)) && !/^(figure|table|math|svg|hgroup|header)$/.test(named(el))
    if (wraps) { jobs.push([el, below ? 0 : near(top), near(bottom)]); kids.forEach(visit); return }
    const plain = Math.abs(parseFloat(c.fontSize) - body) < body * .3 && !el.querySelector('img, table, math, svg') && !/^(h[1-6]|hgroup|figure|table|hr|img|header)$/.test(named(el))
    const h = el.getBoundingClientRect().height
    if (el.classList.contains('opening')) { jobs.push([el, (book.web ? 0 : tallPage ? 4 : 1) * L, up(h + 1.5 * L) - h]); below = true; return }
    if (/^(h[1-6]|hgroup)$/.test(el.localName)) { jobs.push([el, below ? 0 : 2 * L, up(h + .7 * L) - h]); below = true; return }
    // Body lines are already on the grid. Anything else is given enough room below to put the next line back on it.
    const even = plain && Math.abs(h / L - Math.round(h / L)) < .03, z = parseFloat(el.style.zoom) || 1
    jobs.push([el, (below ? 0 : near(top)) / z, (even ? near(bottom) : up(h + (plain ? near(bottom) : Math.min(bottom, 2 * L))) - h) / z])
    if (h > 1) below = false
  }
  for (const el of s.flow.children) visit(el)
  if (jobs[0]) jobs[0][1] += s.over / 2
  const tall = [...s.flow.querySelectorAll('.l.tall')].map(l => { const h = l.getBoundingClientRect().height; return [l, h < L * 1.5 ? L : up(h)] })
  for (const [l, h] of tall) l.style.height = `${h}px`
  for (const [el, top, bottom] of jobs) { el.style.marginTop = `${top}px`; el.style.marginBottom = `${bottom}px` }
  // Whatever the book put in between (boxes, borders, tables), the next line of text goes back on the grid.
  const base = s.flow.getBoundingClientRect().top + s.over / 2, nudges = []
  let shift = 0
  for (const p of s.flow.querySelectorAll('.set')) {
    const y = p.getBoundingClientRect().top - base + shift, need = up(y) - y
    if (need > .6) { nudges.push([p, need]); shift += need }
  }
  for (const [p, need] of nudges) p.style.paddingTop = `${need}px`
}

// Decides where each page ends. A heading stays with its text, and a paragraph never leaves one line alone on a page.
function paginate(s) {
  const L = parseFloat(root.style.getPropertyValue('--line')), R = Math.round(parseFloat(root.style.getPropertyValue('--h')) / L), base = s.flow.getBoundingClientRect().top + s.over / 2
  const atoms = []
  const gather = el => {
    if (el.classList.contains('set')) { const n = el.children.length; [...el.children].forEach((l, k) => atoms.push({ el: l, k, n })); return }
    const c = getComputedStyle(el)
    if (c.display === 'none' || c.position === 'absolute' || c.float !== 'none') return
    const whole = /^(h[1-6]|hgroup|header|figure|table|img|svg|math|hr)$/.test(named(el))
    if (!whole && [...el.children].some(k => boxes.test(getComputedStyle(k).display))) return [...el.children].forEach(gather)
    atoms.push({ el, whole, keep: /^(h[1-6]|hgroup|header)$/.test(el.localName) })
  }
  ;[...s.flow.children].forEach(gather)
  for (const a of atoms) { const b = a.el.getBoundingClientRect(); a.row = Math.round((b.top - base) / L); a.rows = Math.max(1, Math.ceil(b.height / L - .06)); if (a.n === undefined && a.rows < 7) a.whole = true }
  const breaks = []
  let top = 0, from = 0
  for (let i = 0; i < atoms.length; i++) {
    const a = atoms[i]
    if (a.row + a.rows - top <= R) continue
    if (!a.whole && a.n === undefined && a.row - top < R - 1) { while (a.row + a.rows - top > R) top += R; from = i + 1; continue }   // lines the browser broke; let it carry on over the page
    let k = i
    if (a.n > 3 && a.k === a.n - 1) k--
    if (atoms[k].k === 1) k--
    // A chapter's first capital stands beside three lines, and they all stay with it.
    let first = i
    if (atoms[k].k < 3 && atoms[k].el.parentElement.classList.contains('initial')) first = k -= atoms[k].k
    while (k > from && atoms[k - 1].keep) k--
    if (k <= from) k = first > from ? first : i
    if (k === from && a.rows > R) { top = a.row + a.rows; from = i + 1; continue }
    breaks.push(atoms[k].el); top = atoms[k].row; from = k; i = k
  }
  // At the top of a page WebKit pushes a line down until its tallest letters fit. Take that back out of the space below.
  const pushes = breaks.map(el => {
    if (!/^(h[1-6]|hgroup|header|p)$/.test(el.localName) || !el.textContent.trim()) return 0
    const r = document.createRange(); r.selectNodeContents(el)
    return Math.max(0, ((r.getClientRects()[0]?.height ?? 0) - parseFloat(getComputedStyle(el).lineHeight)) / 2 - s.over / 2) || 0
  })
  breaks.forEach((el, k) => {
    // The page breaks before the whole list or section that starts here, not inside it, or its margin would go first and
    // take a page to itself. The same goes for space below the last thing on the page.
    const outer = [el]
    while (outer[0].parentElement !== s.flow && !before(outer[0])) outer.unshift(outer[0].parentElement)
    for (const o of outer) { o.style.marginTop = '0px'; if (o.classList.contains('set')) o.style.paddingTop = '0px' }
    for (let above = before(outer[0]); above && !above.closest('math, svg'); above = above.lastElementChild) above.style.marginBottom = '0px'
    outer[0].style.breakBefore = 'column'; outer[0].style.marginTop = `${s.over / 2}px`
    if (pushes[k]) el.style.marginBottom = `${parseFloat(el.style.marginBottom) - pushes[k]}px`
  })
}

// ---------- typesetting ----------
// Knuth and Plass's paragraph builder. Browsers (and Kindles) fill one line, then the next, and stretch what's left.
// This weighs every way of breaking the whole paragraph and picks the one whose spacing is most even, letting spaces
// tighten as well as widen, letters give by a hair, and light punctuation hang a little into the margin.

const HANG = { '.': .7, ',': .6, '-': .6, '‐': .6, ':': .4, ';': .35, '–': .3, '—': .2, '”': .5, '’': .6, '"': .5, "'": .6, '!': .15, '?': .1, ')': .1 }
const HANG_LEFT = { '“': .5, '‘': .6, '"': .5, "'": .6, '(': .1, '«': .3 }

function breather(i) {
  let since = performance.now()
  return async () => {
    if (hurry.has(i) || performance.now() - since < 5) return
    await new Promise(r => setTimeout(r))
    since = performance.now()
  }
}

// Sizes a chapter's first letter from the letters themselves: as tall as three lines, less the space above the first.
const rule = document.createElement('canvas').getContext('2d')
function initial(p) {
  const drop = p.querySelector('.drop'), c = getComputedStyle(p), L = parseFloat(root.style.getPropertyValue('--line')), em = parseFloat(c.fontSize)
  rule.font = `400 100px ${c.fontFamily}`
  const H = rule.measureText('H'), m = rule.measureText(drop.textContent), up = m.fontBoundingBoxAscent / 100, down = m.fontBoundingBoxDescent / 100, cap = H.actualBoundingBoxAscent / 100
  const size = (2 * L + cap * em) / cap, foot = L / 2 + (up - down) / 2 * em + 2 * L     // the third line's baseline
  drop.style.cssText = `font-size:${size}px;line-height:${2 * (foot - (up - down) / 2 * size)}px;left:${m.actualBoundingBoxLeft / 100 * size - 1.5}px`
  return (m.actualBoundingBoxLeft + m.actualBoundingBoxRight) / 100 * size + em * .32
}

async function typeset(s) {
  const paragraphs = new Set()
  for (const { node } of s.nodes) {
    if (!node.data.trim() || book.paper && node.parentElement.closest('.tex')) continue
    let el = node.parentElement
    while (el !== s.flow && getComputedStyle(el).display.startsWith('inline')) el = el.parentElement
    if (el !== s.flow) paragraphs.add(el)
  }
  const ruler = new Ruler(), jobs = [], breathe = breather(s.i)
  for (const p of paragraphs) {
    await breathe()
    if (p.closest('table:not(.laid), .tag, .ruled, pre, math, svg, h1, h2, h3, h4, h5, h6, .ltx_note_outer') || p.querySelector('br, ruby, .runs') || /[\u0590-\u08ff\u0e00-\u0eff\u2e80-\u9fff\uac00-\ud7af]/.test(p.textContent)) continue
    const c = getComputedStyle(p)
    if (c.textAlign !== 'justify' || [...p.querySelectorAll('*')].some(e => { if (e.closest('math, svg') || e.className === 'drop') return false; const k = getComputedStyle(e); return k.float !== 'none' || (!k.display.startsWith('inline') && k.display !== 'none' && k.display !== 'contents') })) continue
    // A paragraph the book runs on in the line stays in it once the lines come between the two.
    for (const e of p.querySelectorAll('p, div, section, blockquote')) e.style.display = 'inline'
    const box = p.getBoundingClientRect(), measure = box.width - parseFloat(c.paddingLeft) - parseFloat(c.paddingRight) - parseFloat(c.borderLeftWidth) - parseFloat(c.borderRightWidth)
    if (measure < 120) continue
    jobs.push({ p, measure, indent: parseFloat(c.textIndent) || 0, em: parseFloat(c.fontSize), drop: p.classList.contains('initial') ? initial(p) : 0, items: itemize(p, ruler) })
  }
  const words = new Set()
  for (const j of jobs) for (const t of j.items) if (t.word) words.add(t.word)
  const splits = words.size ? await webkit.messageHandlers.hyphens.postMessage({ words: [...words], lang: s.lang }) : {}
  for (const j of jobs) for (const t of j.items) if (t.word) {
    t.cuts = (splits[t.word] ?? []).map(k => t.from + t.at + k)
    for (const c of t.cuts) ruler.want(t.node, t.from, c)
  }
  ruler.measure()
  for (const j of jobs) { for (const t of j.items) t.width ??= ruler.width(t.node, t.from, t.to); j.lines = build(j, ruler); await breathe() }
  // WebKit updates every live range on every cut. One per line makes a long chapter take quadratic time.
  const cut = document.createRange()
  for (const j of jobs) if (j.lines) { pour(j, cut); await breathe() }
  // At very large sizes a first paragraph can't be set around its capital, so it begins with an ordinary letter.
  for (const p of s.flow.querySelectorAll('.initial:not(.set)')) { p.classList.remove('initial'); p.querySelector('.drop').replaceWith(...p.querySelector('.drop').childNodes) }
}

// Measures words to a fraction of a pixel. (Asking for the box of a stretch of text is simpler, but WebKit rounds it.)
// Each distinct word in each typeface is laid out once, all together.
class Ruler {
  styles = new Map(); faces = new Map()
  face(node) {
    const el = node.parentElement
    if (!this.styles.has(el)) {
      const c = getComputedStyle(el), k = [c.fontStyle, c.fontWeight, c.fontSize, c.fontVariantCaps, c.fontFamily, c.textTransform, c.letterSpacing].join('|')
      if (!this.faces.has(k)) this.faces.set(k, { el, words: new Map() })
      this.styles.set(el, this.faces.get(k))
    }
    return this.styles.get(el)
  }
  want(node, from, to) { this.face(node).words.set(node.data.slice(from, to), 0) }
  width(node, from, to) { return this.face(node).words.get(node.data.slice(from, to)) }
  measure() {
    const made = []
    for (const { el, words } of this.faces.values()) {
      const box = document.createElement('span')
      box.className = 'ruler'
      for (const w of words.keys()) { const t = document.createElement('span'); t.textContent = w; box.append(t) }
      el.append(box); made.push([box, words])
    }
    for (const [box, words] of made) { let k = 0; for (const w of words.keys()) words.set(w, box.children[k++].getBoundingClientRect().width) }
    for (const [box] of made) box.remove()
  }
}

function itemize(p, ruler) {
  const items = [], w = document.createTreeWalker(p, NodeFilter.SHOW_TEXT | NodeFilter.SHOW_ELEMENT, n => {
    if (n.nodeType === 3) return n.parentElement.className === 'drop' ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT
    return /^(math|img|svg)$/.test(n.localName) || n.classList.contains('tex') ? NodeFilter.FILTER_ACCEPT : getComputedStyle(n).display === 'none' ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_SKIP
  })
  let inside = null
  while (w.nextNode()) {
    const n = w.currentNode
    if (inside?.contains(n)) continue
    if (n.nodeType === 1) { inside = n; items.push({ kind: 'box', width: n.getBoundingClientRect().width, chars: 0, node: n, from: 0, to: 0 }); continue }
    for (const m of n.data.matchAll(/ |\n|[^ \n—–-]+[—–-]*|[—–-]+/g)) {
      const from = m.index, to = from + m[0].length
      if (m[0] === ' ' || m[0] === '\n') { if (items.length && items.at(-1).kind !== 'glue') { ruler.want(n, from, to); items.push({ kind: 'glue', node: n, from, to }) }; continue }
      const word = m[0].match(/[\p{L}\p{M}]{5,}/u)
      ruler.want(n, from, to)
      items.push({ kind: 'box', chars: m[0].length, node: n, from, to, word: word?.[0], at: word?.index, open: /[—–-]$/.test(m[0]) })
    }
  }
  while (items.at(-1)?.kind === 'glue') items.pop()
  return items
}

function build({ measure, indent, em, drop, items }, ruler) {
  // Total width, stretch and shrink up to each item, so any line can be weighed in one subtraction.
  const hyphen = ruler.hyphen ??= (() => { const t = document.createElement('span'); t.className = 'ruler'; t.textContent = '-'; items[0].node.parentElement.append(t); const w = t.getBoundingClientRect().width; t.remove(); return w })()
  const n = items.length, W = [0], Y = [0], Z = [0], breaks = []
  items.forEach((t, i) => {
    const glue = t.kind === 'glue'
    // A good space is a touch wider than Literata's own, and never less than about a sixth of an em.
    W.push(W[i] + t.width * (glue ? 1.1 : 1))
    Y.push(Y[i] + (glue ? t.width * .6 : t.chars * em * .006))
    Z.push(Z[i] + (glue ? t.width * .24 : t.chars * em * .003))
  })
  const last = i => items[i]?.node.nodeType === 3 ? items[i].node.data[items[i].to - 1] : ''
  const first = i => items[i]?.node.nodeType === 3 ? items[i].node.data[items[i].from] : ''
  // Places a line may end: at a space, after a dash, or inside a word.
  items.forEach((t, i) => {
    if (t.kind === 'glue') { if (i) breaks.push({ i, next: i + 1, cut: 0, extra: 0, cost: 0, hang: hang(i - 1, last(i - 1)) }); return }
    for (const cut of t.cuts ?? []) {
      const a = ruler.width(t.node, t.from, cut)
      breaks.push({ i, next: i, cut, part: a, extra: a + hyphen, cost: cut - t.from - t.at < 3 ? 130 : 80, hyphen: true, hang: hyphen * HANG['-'] })
    }
    if (t.open && items[i + 1]?.kind === 'box') breaks.push({ i: i + 1, next: i + 1, cut: 0, extra: 0, cost: 25, hang: hang(i, last(i)) })
  })
  breaks.push({ i: n, next: n, cut: 0, extra: 0, cost: 0, end: true, hang: 0 })
  function hang(i, c) { return c in HANG ? HANG[c] * em * (c === '—' ? .9 : c === '–' ? .5 : .24) : 0 }

  for (const loosest of [1.6, 3.5, 9]) {
    let active = [{ next: 0, part: 0, cut: 0, line: 0, total: 0, fit: 1, from: null, hangLeft: 0 }]
    for (const b of breaks) {
      const best = [], keep = []
      for (const a of active) {
        if (b.i < a.next || (b.next === a.next && b.cut <= a.cut)) { keep.push(a); continue }
        const same = b.cut && a.cut && b.i === a.next
        const natural = same ? b.extra - a.part : W[b.i] - W[a.next] - a.part + b.extra
        const room = measure - (a.line ? 0 : indent) - (a.line < 3 ? drop : 0) + b.hang + a.hangLeft, spare = room - natural
        const y = Y[b.i] - Y[a.next], z = Z[b.i] - Z[a.next]
        const r = spare >= 0 ? (y ? spare / y : spare ? 99 : 0) : (z ? spare / z : -99)
        if (r >= -1) keep.push(a)
        if (r < -1 || (r > loosest && !b.end)) continue
        const ratio = b.end ? Math.min(r, 0) : r
        const fit = ratio < -.5 ? 0 : ratio < .5 ? 1 : ratio < 1.1 ? 2 : 3
        let cost = (10 + 100 * Math.abs(ratio) ** 3 + b.cost) ** 2
        if (b.hyphen && a.hyphen) cost += a.from?.hyphen ? 400000 : 40000
        if (Math.abs(fit - a.fit) > 1) cost += 6000
        if (b.end && a.hyphen) cost += 6000
        if (b.end && natural < measure * .14) cost += 9000
        const total = a.total + cost
        if (!best[fit] || total < best[fit].total) {
          const c = b.cut ? items[b.i].node.data[b.cut] : first(b.next)
          best[fit] = { next: b.next, part: b.cut ? b.part : 0, cut: b.cut, line: a.line + 1, total, fit, from: a, b, spare, ratio, room, chars: 0, hyphen: b.hyphen, hangLeft: c in HANG_LEFT ? HANG_LEFT[c] * em * .4 : 0, left: a.hangLeft }
        }
      }
      active = keep.concat(best.filter(Boolean))
      if (!active.length) break
    }
    let end = active.filter(a => a.b?.end).sort((x, y) => x.total - y.total)[0]
    if (!end) continue
    const lines = []
    for (; end.from; end = end.from) lines.unshift(end)
    return lines
  }
  return null       // too narrow to do well; the browser's own lines stand
}

// Give each line its own box, set to exactly the measure.
function pour({ p, lines, indent, em, drop, items }, r) {
  p.classList.add('set')
  const boxes = []
  for (let k = lines.length - 1; k >= 0; k--) {
    const start = lines[k - 1], line = lines[k], box = document.createElement('span')
    // A line with too little in it to reach the edge isn't pulled apart to get there. It ends where it ends.
    const short = k < lines.length - 1 && line.ratio > 3
    box.className = 'l' + (line.hyphen ? ' hy' : '') + (k === lines.length - 1 || short ? ' end' : '') + (k === 0 ? ' top' : '')
    if (!start) r.setStart(p, 0)
    else if (start.cut) r.setStart(items[start.next].node, start.cut)
    else { const t = items[start.next]; t.node.nodeType === 3 ? r.setStart(t.node, t.from) : r.setStartBefore(t.node) }
    r.setEnd(p, p.childNodes.length)
    let letters = 0, spaces = 0, given = 0
    if (items.slice(start?.next ?? 0, line.b.i).some(t => t.node.nodeType === 1)) box.classList.add('tall')
    for (let i = start?.next ?? 0; i < line.b.i; i++) { if (items[i].kind === 'glue') { spaces++; given += items[i].width * .1 } else letters += items[i].chars }
    box.append(r.extractContents())
    // Letters take a small share of the slack, never enough to see; word spaces take the rest.
    const most = em * (line.spare > 0 ? .006 : .003), share = k === lines.length - 1 && line.spare > 0 ? 0 : Math.max(-most, Math.min(most, line.spare * .3 / Math.max(1, letters)))
    if (share) box.style.letterSpacing = `${share.toFixed(3)}px`
    const rest = k === lines.length - 1 && line.spare > 0 ? given : line.spare * (short ? 1.4 / line.ratio : 1) + given - share * letters
    if (spaces && (rest < 0 || short || k === lines.length - 1)) box.style.wordSpacing = `${(rest / spaces - (rest < 0 ? .03 : 0)).toFixed(3)}px`
    if (line.left) box.style.marginLeft = `${-line.left.toFixed(2)}px`
    if (line.b.hang) box.style.marginRight = `${-line.b.hang.toFixed(2)}px`
    if (k === 0 && indent) box.style.textIndent = `${indent}px`
    if (drop && k < 3) box.style.paddingLeft = `${drop}px`
    boxes.unshift(box)
  }
  p.append(...boxes)
}

// ---------- places ----------

const gap = () => parseFloat(root.style.getPropertyValue('--gap'))
const stride = () => parseFloat(root.style.getPropertyValue('--w')) + gap()

function nodeIndex(s, offset) {
  let lo = 0, hi = s.nodes.length - 1
  while (lo < hi) { const mid = (lo + hi + 1) >> 1; s.nodes[mid].at <= offset ? lo = mid : hi = mid - 1 }
  return lo
}

function find(s, offset) {
  const n = s.nodes[nodeIndex(s, offset)]
  return n ? [n.node, Math.min(Math.max(0, offset - n.at), n.node.length)] : [s.flow, 0]
}

function range(s, start, end) {
  const r = document.createRange()
  // It ends after its last letter, not before the next one: WebKit would colour the whole of a line it only touched.
  const [last, at] = find(s, Math.max(start, end - 1))
  r.setStart(...find(s, start)); r.setEnd(last, end > start ? Math.min(at + 1, last.length ?? at) : at)
  if (book.paper) {
    const a = r.startContainer.parentElement?.closest('.tex'), b = last.parentElement?.closest('.tex')
    if (a) r.setStartBefore(a)
    if (b) r.setEndAfter(b)
  }
  return r
}

function columnOf(s, node, at) {
  const r = document.createRange()
  r.setStart(node, at); r.setEnd(node, Math.min(at + 1, node.length))
  const box = (book.paper && node.parentElement.closest('.tex') || r).getClientRects()[0]
  if (!box || (!box.width && !box.height)) return null
  const col = Math.floor((box.left - corner(s).left + 2) / stride())
  return col < 0 ? null : col       // some headings are hidden far off the page
}

function columnAt(s, offset) {
  for (let o = offset; o < Math.min(s.length, offset + 400); o++) {
    const c = columnOf(s, ...find(s, o))
    if (c !== null) return Math.min(c, s.cols - 1)
  }
  return offset ? s.cols - 1 : 0
}

// First character that sits in column `col` or later.
function firstIn(s, col) {
  if (col <= 0) return 0
  if (col >= s.cols) return s.length
  const seen = s.seen
  let lo = 0, hi = seen.length
  const last = n => { for (let k = n.node.length - 1; k >= 0; k--) { const c = columnOf(s, n.node, k); if (c !== null) return c } return -1 }
  while (lo < hi) { const mid = (lo + hi) >> 1; last(seen[mid]) >= col ? hi = mid : lo = mid + 1 }
  const n = seen[lo]
  if (!n) return s.length
  let a = 0, b = n.node.length - 1
  while (a < b) { const mid = (a + b) >> 1; (columnOf(s, n.node, mid) ?? -1) >= col ? b = mid : a = mid + 1 }
  return n.at + a
}

function offsetOf(s, node, o) {
  if (node.nodeType === 3) return (s.starts.get(node) ?? 0) + o
  const r = document.createRange()
  r.setStart(node, o)
  for (const n of s.nodes) if (r.comparePoint(n.node, 0) >= 0) return n.at
  return s.length
}

// ---------- showing ----------

// Where each chapter lies along the strip. The one you're in, and those either side of it, once they're ready. Nothing on
// the strip ever moves while you're on it; after a jump it starts again from the middle.
const placed = new Map(), MIDDLE = 300, LONG = 900
let long = LONG       // how many screens the strip is now: a chapter can be longer than most books
// Where the first line of a chapter's first page begins. (Its box takes in the margins.)
function corner(s) {
  const b = s.flow.getBoundingClientRect(), of = getComputedStyle(s.flow)
  return { left: b.left + parseFloat(of.paddingLeft), top: b.top + parseFloat(of.paddingTop) }
}
const screen_ = () => up * stride(), screens = s => Math.ceil(s.cols / up)

function lay(s, at) {
  placed.set(s.i, at)
  s.el.style.left = `${at * screen_()}px`; s.el.style.width = `${screens(s) * screen_()}px`
  s.el.classList.add('on')
}
function neighbours() {
  const s = ready.get(here.section), at = placed.get(here.section)
  if (!s || at === undefined) return
  const before = [...placed.keys()].join()
  for (const i of [...placed.keys()]) if (Math.abs(i - s.i) > 1 || !ready.has(i)) { placed.delete(i); ready.get(i)?.el.classList.remove('on') }
  const next = ready.get(s.i + 1), prev = ready.get(s.i - 1)
  if (next && !placed.has(next.i)) lay(next, at + screens(s))
  if (prev && !placed.has(prev.i)) lay(prev, at - screens(prev))
  // How far the finger can go.
  const from = prev ? placed.get(prev.i) : at, to = next ? placed.get(next.i) + screens(next) : at + screens(s)
  post('strip', { from, to: to - 1 })
  if (back || before !== [...placed.keys()].join()) paint()
}

// Puts a page in front of you, now.
function put(s, col, offset) {
  here = { section: s.i, col: Math.floor(col / up) * up, offset }
  let at = placed.get(s.i)
  if (at === undefined || at < 40 || at + screens(s) > long - 40) {
    for (const i of placed.keys()) ready.get(i)?.el.classList.remove('on')
    placed.clear()
    long = Math.max(LONG, MIDDLE + screens(s) + MIDDLE)
    stage.style.width = `${long * screen_()}px`
    lay(s, at = MIDDLE)
    paint()
  }
  scrollTo((at + here.col / up) * screen_(), 0)
  neighbours()
}

// The finger has carried another page on to the screen.
F.at = k => {
  for (const [i, at] of placed) {
    const s = ready.get(i), col = (k - at) * up
    if (!s || col < 0 || col >= screens(s) * up) continue
    if (i === here.section && col === here.col) return
    here = { section: i, col }
    turned = true
    neighbours()
    settle(s)
    return
  }
}
let busy = 0, turned = false
// Publish the place with the turn. A jump or a fold can start before the next frame.
function settle(s) {
  report(s)
  tidy(s.i)
}

async function show(i, place) {
  const s = await section(i)
  put(s, place.col === 'last' ? s.cols - 1 : place.col ?? columnAt(s, place.offset ?? 0), place.offset)
  report(s, place.reflow)
  await frame()
  tidy(i)
  return true
}

// A tap turns the page inside the tap itself.
function flip(forward) {
  const s = ready.get(here.section)
  if (busy || !s) return forward ? F.next() : F.prev()
  let to = s, col = here.col + (forward ? up : -up)
  if (col < 0 || col >= s.cols) {
    const i = here.section + (forward ? 1 : -1)
    if (i < 0 || i >= book.spine.length) return post(forward ? 'end' : 'start')
    if (!(to = ready.get(i))) return forward ? F.next() : F.prev()
    col = forward ? 0 : to.cols - 1
  }
  put(to, col)
  turned = true
  settle(to)
}

function report(s, reflow = false) {
  here.offset ??= firstIn(s, here.col)
  touched = performance.now()
  post('page', { reflow, section: s.i, offset: here.offset, end: firstIn(s, here.col + up), col: here.col, cols: s.cols, length: s.length, up, turned, opens: !!s.flow.querySelector('.opening') })
  turned = false
}

// Keep the chapters on either side ready so crossing a chapter is as fast as any other page. Unless you're about to, that
// waits until your hand is still.
let touched = 0
const still = async () => { while (performance.now() - touched < 600) await new Promise(r => setTimeout(r, 120)) }
const edge = () => { const s = ready.get(here.section); return !s || here.col < up * 2 || here.col + up * 3 >= s.cols }
function tidy(i) {
  setTimeout(async () => {
    for (const k of [...live.keys()]) {
      if (Math.abs(k - i) <= 1) continue
      const old = await live.get(k)
      if (Math.abs(k - here.section) <= 1 || here.section !== i) continue
      old.el.remove(); live.delete(k); ready.delete(k); hurry.delete(k); placed.delete(k)
    }
    for (const k of [i + 1, i - 1]) {
      if (k < 0 || k >= book.spine.length) continue
      if (!live.has(k) && !edge()) await still()
      if (here.section === i) { await section(k, true); neighbours() }
    }
  }, 60)
}

async function layout() {
  if (!book) return
  // The chapter you're looking at first; its neighbours are set again when they're next needed.
  placed.clear()
  for (const [k, p] of live) if (k !== here.section) { live.delete(k); ready.delete(k); hurry.delete(k); p.then(s => s.el.remove()) }
  await compose(await section(here.section))
}


// ---------- called from the app ----------

// A paper comes as one long page. Set whole, it takes seconds and a gigabyte before there's anything to see. So it's divided
// where it divides itself, at its headings, and set a part at a time like the chapters of a book.
const PART = 14000
F.parts = async b => {
  const url = new URL(b.spine[0], new URL(b.base, location.href)), text = await fetch(url).then(r => r.text())
  let doc = new DOMParser().parseFromString(text, 'application/xhtml+xml')
  if (doc.querySelector('parsererror') || !doc.body) doc = new DOMParser().parseFromString(text, 'text/html')
  const heading = n => n.nodeType === 1 && (/^h[1-6]$/.test(n.localName) || !!n.firstElementChild && heading(n.firstElementChild))
  const units = []
  const gather = (el, path) => {
    for (const n of el.childNodes) {
      const size = n.textContent.length, list = n.nodeType === 1 && n.matches('.ltx_biblist')
      if (size > PART && (list || /^(div|section|article|main)$/.test(n.localName) && n.querySelector('h1, h2, h3, h4, h5, h6'))) gather(n, [...path, n])
      // A list of references can be divided anywhere.
      else units.push({ n, path, size, head: n.localName === 'li' || heading(n) })
    }
  }
  gather(doc.body, [])
  const parts = []
  for (const u of units) {
    const now = parts.at(-1), last = now?.units.findLast(u => u.size)
    if (!now || u.head && now.size > PART && !/^h[1-6]$/.test(last?.n.localName)) parts.push({ units: [u], size: u.size })
    else { now.units.push(u); now.size += u.size }
  }
  if (parts.length > 1 && parts.at(-1).size < PART / 3) { const end = parts.pop(); parts.at(-1).units.push(...end.units) }
  if (parts.length < 2) return null
  const seen = new Set(), copy = n => { const c = n.cloneNode(false); if (seen.has(n)) c.removeAttribute('id'); seen.add(n); return c }
  const bodies = parts.map(({ units }) => {
    const body = doc.body.cloneNode(false)
    let open = []          // the boxes it stands in, copied from the whole
    for (const { n, path } of units) {
      let k = 0
      while (k < path.length && open[k]?.of === path[k]) k++
      open = open.slice(0, k)
      for (const of of path.slice(k)) { const box = copy(of); (open.at(-1)?.box ?? body).append(box); open.push({ of, box }) }
      ;(open.at(-1)?.box ?? body).append(n.cloneNode(true))
    }
    return body
  })
  // What pointed somewhere in the whole points at the part it's in now.
  const name = k => `part-${k}.xhtml`, home = new Map()
  bodies.forEach((body, k) => { for (const el of body.querySelectorAll('[id]')) home.set(el.id, k) })
  for (const body of bodies) for (const a of body.querySelectorAll('a[href*="#"]')) {
    const href = a.getAttribute('href'), id = decodeURIComponent(href.slice(href.indexOf('#') + 1))
    if ((href[0] === '#' || /arxiv\.org\/html\//.test(href)) && home.has(id)) a.setAttribute('href', `${name(home.get(id))}#${encodeURIComponent(id)}`)
  }
  const lang = doc.documentElement.getAttribute('lang') || 'en', write = new XMLSerializer()
  return bodies.map((body, k) => ({ name: name(k), html: `<html xmlns="http://www.w3.org/1999/xhtml" lang="${lang}"><head><title></title></head>${write.serializeToString(body)}</html>` }))
}
F.take = b => { book = b }

// Nothing is measured until the type is really here. (fonts.ready isn't enough: it says yes before anyone has asked.)
const type = font => Promise.all([`400 18px ${font}`, `italic 400 18px ${font}`].map(f => document.fonts.load(f)))

F.open = async (b, place, look, m) => {
  if (b.paper) loadMath()
  await type(look.vars['--font'])
  book = b; marks = m; names = []
  stage.replaceChildren(); live.clear(); ready.clear(); hurry.clear(); placed.clear()
  style(look)
  shape = mould(look)
  return show(Math.min(place.section, b.spine.length - 1), { offset: place.offset })
}

function style({ vars, night, pages, even, complete }) {
  for (const [k, v] of Object.entries(vars)) root.style.setProperty(k, v)
  root.style.setProperty('--up', pages)
  root.classList.toggle('night', night); root.classList.toggle('complete', !!complete)
  fades(vars['--ink'], vars['--paper'])
  up = pages; justify = even
}

let shape = ''
// Everything the page numbers depend on. The first is this engine's own: raise it when books start to break differently.
const mould = ({ vars, even }) => [book?.paper ? 6 : 4, even, ...['--size', '--line', '--font', '--weight', '--w', '--h', '--optical', '--stroke'].map(k => vars[k])].join()
F.look = async (look, focus) => {
  const now = mould(look), was = ready.get(here.section), kept = was && picked(was)
  // Go straight to the words under the bar, without first showing the old page's opening line.
  const on = was && focus?.section === here.section && focus.end > firstIn(was, here.col) && focus.start < firstIn(was, here.col + up)
  const offset = kept?.start ?? (on ? Math.max(focus.start, firstIn(was, here.col)) : here.offset)
  if (now === shape) { style(look); placed.clear() }
  else {
    // The page in front of you stays just as it is until the new one is ready to take its place.
    for (const s of reach()) for (const k of PAGE) s.flow.style.setProperty(k, root.style.getPropertyValue(k))
    style(look)
    shape = now
    await type(look.vars['--font'])
    await layout()
  }
  await show(here.section, { offset, reflow: true })
  if (kept) choose(kept)
  return true
}
const PAGE = ['--up', '--w', '--l', '--gap', '--top', '--h', '--size', '--line', '--font', '--weight', '--stroke', '--align', '--wrap', '--optical']
// The words you'd chosen are chosen still.
function choose({ start, end }) {
  const s = ready.get(here.section)
  const r = range(s, start, end), sel = getSelection()
  sel.removeAllRanges(); sel.setBaseAndExtent(r.startContainer, r.startOffset, r.endContainer, r.endOffset)
}
// Where some words are on the screen, if they're on it.
F.box = (i, start, end) => {
  const s = ready.get(i)
  return s && i === here.section && end > firstIn(s, here.col) && start < firstIn(s, here.col + up) ? box(s, { start, end }) : null
}

// What follows is asked of a page of its own that nobody looks at, so it can take as long as it likes.
F.study = async (b, look) => {
  await type(look.vars['--font'])
  book = b; style(look); shape = mould(look)
}
// How many pages each chapter takes, so pages can be numbered. `places` are offsets in each chapter to find the page of.
F.count = async places => {
  const cols = [], at = []
  for (let i = 0; i < book.spine.length; i++) {
    const s = await section(i)
    cols.push(s.cols)
    at.push((places[i] ?? []).map(o => columnAt(s, o)))
    s.el.remove(); live.delete(i); ready.delete(i)
  }
  return { cols, at }
}
F.shape = () => shape
let held = false
F.hold = on => { held = on }

F.next = async () => {
  turned = true
  const s = await section(here.section)
  if (here.col + up < s.cols) return show(here.section, { col: here.col + up })
  if (here.section + 1 < book.spine.length) return show(here.section + 1, { col: 0 })
  return false
}
F.prev = async () => {
  turned = true
  if (here.col > 0) return show(here.section, { col: Math.max(0, here.col - up) })
  if (here.section > 0) return show(here.section - 1, { col: 'last' })
  return false
}
F.go = (i, offset) => show(i, { offset })
F.link = async href => {
  const url = new URL(href, new URL(book.base, location.href)), bare = url.href.split('#')[0]
  const i = book.spine.findIndex(h => new URL(h, new URL(book.base, location.href)).href === bare)
  if (i < 0) return false
  const s = await section(i), el = url.hash && s.flow.querySelector(`[data-id="${CSS.escape(decodeURIComponent(url.hash.slice(1)))}"]`)
  return show(i, { offset: el ? offsetOf(s, el, 0) : 0 })
}

let found = null
const calm = matchMedia('(prefers-reduced-motion: reduce)'), SWEEP = 240
const key = m => `${m.section}:${m.start}:${m.end}`
const drawn = new Map()       // when each new highlight was begun, so drawing the page again doesn't begin it again

F.marks = m => {
  const old = new Set(marks.map(key)), now = new Set(m.map(key))
  for (const k of m) if (k.hue && !old.has(key(k))) drawn.set(key(k), performance.now())
  const gone = marks.filter(k => k.hue && !now.has(key(k)))
  marks = m
  paint()
  // One you take off fades out.
  for (const k of calm.matches ? [] : gone) {
    const s = ready.get(k.section), old = s && strokes(s, k)
    if (!old) continue
    for (const b of old) { b.classList.add('gone'); b.onanimationend = () => b.remove() }
    s.under.append(...old)
  }
}

// Arrive at a passage and the rest of the page steps back for a moment to leave those words standing.
const BACK = 5
let back = 0, stood = null, stepping = false

function step() {
  stood = found ?? stood
  if (stepping) return
  stepping = true
  const next = () => {
    const goal = found ? BACK : 0
    back = calm.matches ? goal : back + Math.sign(goal - back)
    rest()
    if (back !== goal) return setTimeout(next, 34)
    stepping = false
  }
  next()
}
function rest() {
  const s = ready.get(here.section)
  for (let k = 1; k <= BACK; k++) CSS.highlights.delete(`back${k}`)
  if (!s) return
  const on = back && stood?.section === s.i, from = on ? firstIn(s, here.col) : 0, to = on ? firstIn(s, here.col + up) : 0
  s.under.classList.toggle('back', !!on)
  for (const h of s.hyphens) h.line.classList.toggle('back', !!on && h.at > from && h.at <= to && (h.at <= stood.start || h.at > stood.end))
  if (!on) return
  // Everything on the page but the words left standing.
  const away = [[from, Math.min(to, stood.start)], [Math.max(from, stood.end), to]].filter(([a, b]) => b > a)
  CSS.highlights.set(`back${back}`, new Highlight(...away.map(([a, b]) => range(s, a, b))))
}

// WebKit doesn't look up variables inside ::highlight, so the colours are written in whenever they change.
const inks = document.head.appendChild(document.createElement('style'))
function fades(ink, paper) {
  const [a, b] = [ink, paper].map(c => c.match(/[\d.]+/g).map(Number)), mix = t => `rgb(${a.map((v, i) => Math.round(v + (b[i] - v) * t)).join()})`
  inks.textContent = `::highlight(notice) { background-color: ${mix(.82)} }` + Array.from({ length: BACK }, (_, k) => `::highlight(back${k + 1}) { color: ${mix((k + 1) / BACK * .78)} }`).join('\n')
}

const reach = () => [...placed.keys()].map(i => ready.get(i)).filter(Boolean)

// Letters don't stand in the middle of their line, and it isn't the same in every face. How far down their own middle is,
// from the top of a d to the foot of a p.
const lows = new Map()
function sink(s) {
  const c = getComputedStyle(s.flow), font = `${c.fontWeight} ${c.fontSize} ${c.fontFamily}`
  if (!lows.has(font)) {
    rule.font = font
    const d = rule.measureText('d'), p = rule.measureText('p')
    lows.set(font, (d.fontBoundingBoxAscent - d.fontBoundingBoxDescent - d.actualBoundingBoxAscent + p.actualBoundingBoxDescent) / 2)
  }
  return lows.get(font)
}

// A highlight as a marker leaves it: one stroke to a line, behind the words, and in a justified page flush with its edges.
function strokes(s, m) {
  const f = corner(s), wide = stride(), w = parseFloat(root.style.getPropertyValue('--w')), lines = linesOf(s, m.start, m.end), low = sink(s)
  // A hyphen added at the end of a line isn't part of the text, so it's told separately.
  for (const h of s.hyphens) if (h.at > m.start && h.at <= m.end) {
    const b = h.line.getClientRects()[0], l = b && lines.find(l => Math.abs(l.y - (b.top + b.height / 2 - f.top)) < l.h / 2 && l.r > b.left - f.left && l.l < b.right - f.left)
    if (l) l.r = Math.max(l.r, b.right - f.left)
  }
  // When the lines stand far apart a marker is still only as broad as the words are tall.
  const broad = parseFloat(root.style.getPropertyValue('--size')) * 1.35
  const began = drawn.get(key(m)), since = began === undefined ? SWEEP : performance.now() - began, each = SWEEP / lines.length
  return lines.map(({ y, l, r, h: line }, n) => {
    const h = Math.abs(line - parseFloat(root.style.getPropertyValue('--line'))) < 1 ? Math.min(line, broad) : line, left = Math.floor((l + 8) / wide) * wide, box = document.createElement('mark')
    if (justify && Math.abs(l - left) < 9) l = left
    if (justify && Math.abs(r - left - w) < 9) r = left + w + 3
    box.style.cssText = `left:${l - 2}px;width:${r - l + 4}px;top:${y - h / 2 + 1 + low}px;height:${h - 2}px;background:var(--${m.hue})`
    if (since < SWEEP && !calm.matches) box.style.animation = `stroke ${each}ms ${n * each - since}ms linear both`
    return box
  })
}

// The lines a passage covers, measured from the corner of the first page of the chapter.
function linesOf(s, start, end) {
  const L = parseFloat(root.style.getPropertyValue('--line')), f = corner(s), wide = stride(), lines = [], r = document.createRange()
  for (let i = nodeIndex(s, start); i < s.nodes.length; i++) {
    const { node, at } = s.nodes[i]
    if (at >= end) break
    if (at + node.length <= start || !node.data.trim()) continue
    r.setStart(node, Math.max(0, start - at)); r.setEnd(node, Math.min(node.length, end - at))
    const face = book.paper && node.parentElement.closest('.tex')
    if (face && at > start && i && face.contains(s.nodes[i - 1].node)) continue
    for (const b of (face || r).getClientRects()) {
      if (b.width < 1) continue
      const y = b.top + b.height / 2 - f.top, l = b.left - f.left, h = b.height > L * 1.3 ? b.height : L, k = Math.floor((l + 2) / wide), had = lines.at(-1)
      // Raised figures and other small letters belong to the line they're in.
      if (had && had.k === k && Math.abs(had.y - y) < L * .45) { had.l = Math.min(had.l, l); had.r = Math.max(had.r, b.right - f.left) } else lines.push({ k, y, l, r: b.right - f.left, h })
    }
  }
  return lines
}

function paint() {
  if (back) rest()
  const wide = stride()
  for (const s of reach()) {
    const out = document.createDocumentFragment()
    for (const m of marks) {
      if (m.section !== s.i) continue
      if (m.hue) out.append(...strokes(s, m))
      // What you only asked about has a line under it.
      else for (const { y, l, r, h } of linesOf(s, m.start, m.end)) {
        const i = document.createElement('i')
        i.style.cssText = `left:${l}px;width:${r - l}px;top:${y + h * .36}px`
        out.append(i)
      }
      if (!m.note) continue
      // A point in the margin: you wrote beside this.
      const first = linesOf(s, m.start, Math.min(m.end, m.start + 60))[0]
      if (!first) continue
      const dot = document.createElement('b')
      dot.style.cssText = `top:${first.y - 2.5}px;left:${Math.floor((first.l + 8) / wide) * wide - 18}px`
      out.append(dot)
    }
    s.under.replaceChildren(out)
  }
}

F.notice = (i, start, end, phrases) => {
  const s = ready.get(i)
  if (!s || i !== here.section) return
  const a = Math.max(start, firstIn(s, here.col)), b = Math.min(end, firstIn(s, here.col + up))
  if (a >= b) return
  const selected = words(s).slice(a, b), hits = []
  for (const phrase of phrases) {
    const needle = phrase.trim()
    if (!needle) continue
    let at = selected.indexOf(needle)
    while (at >= 0) {
      const left = selected[at - 1] || '', right = selected[at + needle.length] || ''
      if (!/[\p{L}\p{N}]/u.test(left + right)) hits.push(range(s, a + at, a + at + needle.length))
      at = selected.indexOf(needle, at + needle.length)
    }
  }
  if (!hits.length) return
  const mark = new Highlight(...hits)
  CSS.highlights.set('notice', mark)
  setTimeout(() => { if (CSS.highlights.get('notice') === mark) CSS.highlights.delete('notice') }, 1900)
}

F.flash = async (i, start, end) => {
  stood = found = { section: i, start, end }
  back = BACK
  setTimeout(() => { found = null; step() }, 1500)
  return show(i, { offset: start })
}

// The words you've chosen, as places in the chapter.
function picked(s) {
  const sel = getSelection()
  if (sel.isCollapsed) return null
  const r = sel.getRangeAt(0), from = firstIn(s, here.col), to = firstIn(s, here.col + up)
  const start = Math.max(from, s.flow.contains(r.startContainer) ? offsetOf(s, r.startContainer, r.startOffset) : 0), end = Math.min(to, s.flow.contains(r.endContainer) ? offsetOf(s, r.endContainer, r.endOffset) : s.length)
  // Only words, and only those you can see: under the last line of a page WebKit reaches for the first of the next.
  const text = words(s).slice(start, end), lead = text.length - text.trimStart().length
  return text.trim() ? { start: start + lead, end: start + text.trimEnd().length, text: book.paper ? reading(s, start, end).trim() : text.trim() } : null
}
F.selection = hue => {
  const s = ready.get(here.section), out = s && picked(s)
  if (!out) return null
  // The marker starts in the same frame as the selection is lifted.
  if (hue) F.marks([...marks.filter(m => key(m) !== key({ section: s.i, ...out })), { id: '', section: s.i, start: out.start, end: out.end, hue }])
  getSelection().removeAllRanges()
  return { section: here.section, ...out }
}

F.visible = async () => {
  const s = await section(here.section), start = firstIn(s, here.col), end = firstIn(s, here.col + up)
  return { section: here.section, offset: start, text: reading(s, start, end).trim() }
}

// The whole book as text: for search, for the companion, and for knowing how far along you are. `anchors` is, for each
// section, the ids its table of contents points at; each comes back with its character offset.
F.text = async anchors => {
  const out = []
  for (let i = 0; i < book.spine.length; i++) {
    const { body } = await parse(i), s = { flow: body, ...walk(body) }
    s.starts = new Map(s.nodes.map(n => [n.node, n.at]))
    const at = {}
    for (const id of anchors[i] ?? []) { const el = body.querySelector(`[data-id="${CSS.escape(id)}"]`); if (el) at[id] = offsetOf(s, el, 0) }
    out.push({ text: s.nodes.map(n => n.node.data).join(''), at, heads: [...body.querySelectorAll('h1, h2, h3')].map(h => ({ title: h.textContent.replace(/\s+/g, ' ').trim(), offset: offsetOf(s, h, 0), depth: +h.localName[1] })) })
  }
  return out
}

// ---------- touch ----------

// A note as you'd read it out, with its formulas on one line: q·k = Σᵢ₌₁ᵈ qᵢkᵢ.
const LOW = Object.fromEntries([...'0123456789+-−=()aehijklmnoprstuvx'].map((c, i) => [c, '₀₁₂₃₄₅₆₇₈₉₊₋₋₌₍₎ₐₑₕᵢⱼₖₗₘₙₒₚᵣₛₜᵤᵥₓ'[i]]))
const HIGH = Object.fromEntries([...'0123456789+-−=()abcdefghijklmnoprstuvwxyzT'].map((c, i) => [c, '⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁻⁼⁽⁾ᵃᵇᶜᵈᵉᶠᵍʰⁱʲᵏˡᵐⁿᵒᵖʳˢᵗᵘᵛʷˣʸᶻᵀ'[i]]))
function said(el) {
  const small = (map, t, mark) => [...t].every(c => c in map) ? [...t].map(c => map[c]).join('') : t.length > 1 ? `${mark}(${t})` : mark + t
  const part = t => t.length > 1 ? `(${t})` : t
  const read = n => {
    if (n.nodeType === 3) return n.data
    if (n.nodeType !== 1 || n.matches('.ltx_note_mark, .ltx_tag_note, annotation, annotation-xml')) return ''
    const k = [...n.childNodes].filter(c => c.nodeType === 1 || c.data?.trim() || !n.closest('math')).map(read)
    switch (n.localName) {
      case 'msub': case 'munder': return k[0] + small(LOW, k[1], '_')
      case 'msup': return k[0] + small(HIGH, k[1], '^')
      case 'msubsup': case 'munderover': return k[0] + small(LOW, k[1], '_') + small(HIGH, k[2], '^')
      case 'mfrac': return `${part(k[0])}/${part(k[1])}`
      case 'msqrt': return `√${part(k.join(''))}`
      case 'mo': { const t = k.join('').trim(); return /^[=<>≤≥≠≈∼→←∈∉⊂⊆+−×∝≡]$/.test(t) && !n.closest('msub, msup, msubsup, munder, munderover') ? ` ${t} ` : t.replace(/[\u2061-\u2064]/g, '') }
      default: return k.join('')
    }
  }
  return el ? read(el).replace(/\s+/g, ' ').trim() : ''
}

const box = (s, m) => {
  const f = corner(s), on = linesOf(s, m.start, m.end).filter(b => b.l + f.left >= 0 && b.r + f.left <= innerWidth + 1)
  if (!on.length) return null
  const top = Math.min(...on.map(b => b.y - b.h / 2)), bottom = Math.max(...on.map(b => b.y + b.h / 2)), left = Math.min(...on.map(b => b.l)), right = Math.max(...on.map(b => b.r))
  return { x: f.left + left, y: f.top + top, w: right - left, h: bottom - top }
}

// Words are being chosen. As soon as they stop changing, say where they are, so what you can do with them can appear beside them.
let choosing = 0
document.addEventListener('selectionchange', () => {
  const sel = getSelection(), on = !sel.isCollapsed && !!sel.toString().trim()
  clearTimeout(choosing)
  post('selecting', { on })
  if (on) choosing = setTimeout(() => {
    const s = ready.get(here.section), m = s && picked(s), at = m && box(s, m)
    if (!at) return
    // iOS stops at a hyphen. A name is taken whole.
    const all = names[s.i] ?? [], k = all.findIndex((_, k) => !(k % 2) && all[k] <= m.start && all[k + 1] >= m.end)
    if (k >= 0 && all[k + 1] - all[k] > m.end - m.start) return choose({ start: all[k], end: all[k + 1] })
    const now = sel.getRangeAt(0), seen = r => r.right > 0 && r.left < innerWidth
    if ([...now.getClientRects()].some(b => b.width && !seen(b))) { const r = range(s, m.start, m.end); sel.setBaseAndExtent(r.startContainer, r.startOffset, r.endContainer, r.endOffset) }
    post('chosen', { ...at, ...m, section: s.i })
  }, 120)
})

document.addEventListener('copy', async e => {
  const s = await section(here.section), r = getSelection().getRangeAt(0)
  post('copy', { text: reading(s, offsetOf(s, r.startContainer, r.startOffset), offsetOf(s, r.endContainer, r.endOffset)).trim() })
})

// Where the names are that answer when they're touched: for each chapter, beginning and end by turns.
let names = []
F.greet = places => { names = JSON.parse(places) }
function whose(s, x, y) {
  const all = names[s.i], at = all?.length && document.caretRangeFromPoint(x, y)
  if (!at || !s.flow.contains(at.startContainer)) return null
  const o = offsetOf(s, at.startContainer, at.startOffset)
  let lo = 0, hi = all.length / 2
  while (lo < hi) { const mid = (lo + hi) >> 1; all[mid * 2 + 1] < o ? lo = mid + 1 : hi = mid }
  const start = all[lo * 2], end = all[lo * 2 + 1]
  // On the name itself. Beside it, the page still turns.
  return start <= o && [...range(s, start, end).getClientRects()].some(r => x > r.left - 3 && x < r.right + 3 && y > r.top && y < r.bottom) ? { start, end, text: words(s).slice(start, end) } : null
}

// What a link points at, without setting the pages it's on. The part it was in last is kept, since references mostly share one.
let aimed = null
async function target(i, hash) {
  if (aimed?.i !== i || aimed.book !== book) aimed = { i, book, body: (await parse(i)).body }
  const el = aimed.body.querySelector(`[data-id="${CSS.escape(decodeURIComponent(hash.slice(1)))}"]`)
  // Older divided papers can leave the section's id on a blank line at the end of the previous part.
  if (book.paper && el?.matches('section') && !el.textContent.trim() && i + 1 < book.spine.length) {
    const next = (await parse(i + 1)).body.querySelector('h1, h2, h3, h4, h5, h6')
    if (next) return next.closest('section') ?? next
  }
  return el
}

// Something in a paper as a passage: a formula in its own TeX, a table row by row, a figure by what's printed under it.
function excerptOf(el, s) {
  const start = offsetOf(s, el, 0), end = offsetOf(s, el, el.childNodes.length), rows = [...el.querySelectorAll('tr')]
  const text = rows.length && !el.matches('.ltx_equation, .ltx_eqn_table') ? [said(el.querySelector('caption, figcaption')), ...rows.map(r => [...r.cells].map(said).join(' | '))].join('\n') : reading(s, start, end)
  // For the brain: the formula exactly, and the words that lead up to it.
  const tex = [...el.matches('math') ? [el] : el.querySelectorAll('math')].map(m => m.getAttribute('alttext')).filter(Boolean).join(' ')
  return { section: s.i, start, end, text: text.trim() || 'Figure', about: `${reading(s, Math.max(0, start - 700), start)}\n<<${rows.length ? text.trim() : tex || text.trim()}>>` }
}

// A closer look never turns a page. It has its own scroll area for a wide table or a long derivation.
async function inspect(el, s) {
  const panel = document.createElement('dialog'), page = document.createElement('div'), bar = document.createElement('div')
  panel.className = 'lens'
  page.className = 'flow web'
  page.setAttribute('data-paper', '')
  const copy = document.importNode(el, true)
  for (const face of copy.querySelectorAll('.tex')) face.replaceWith(...face.childNodes)
  for (const item of [copy, ...copy.querySelectorAll('[style], .laid')]) {
    item.style.zoom = ''
    item.classList.remove('laid', 'ruled')
  }
  if (copy.matches('section, article, div')) page.classList.add('prose')
  page.append(copy)
  if (page.querySelector('math')) await equations(page)
  const button = (name, action) => {
    const b = document.createElement('button')
    b.textContent = name
    b.onclick = () => { panel.close(); action?.() }
    bar.append(b)
  }
  // While you're looking at it is when the thought comes.
  if (s && el.textContent.trim()) for (const to of ['Idea', 'Explain']) button(to, () => {
    const { x, y, width: w, height: h } = (el.closest('.tex') || el).getBoundingClientRect()
    post('object', { to: to.toLowerCase(), formula: el.matches('.ltx_equation, .ltx_eqn_table, .tex, math'), ...excerptOf(el, s), x, y, w, h })
  })
  button('Done')
  panel.append(bar, page)
  panel.onclick = e => { e.stopPropagation(); e.preventDefault(); if (e.target === panel) panel.close() }
  panel.onclose = () => panel.remove()
  document.body.append(panel)
  panel.showModal()
  document.activeElement?.blur()
}

// Touching away from chosen words only lets go of them. (By the time a click arrives they're already let go.)
let chosen = false
document.addEventListener('touchstart', () => { chosen = !getSelection().isCollapsed }, { capture: true, passive: true })

// `seen`: this page is the one in front of you, and can show a closer look of its own.
async function follow(a, x, y, seen) {
  const url = new URL(a.href), bare = url.href.split('#')[0]
  const i = book.spine.findIndex(h => new URL(h, new URL(book.base, location.href)).href === bare)
  if (i < 0) return post('link', { url: a.href })
  if (a.hasAttribute('data-note') || a.hasAttribute('data-cite')) {
    const el = await target(i, url.hash)
    const text = said(el?.closest('li, aside, p, dd, div') ?? el).replace(/↩.*$/s, '').trim()
    const ref = el?.closest('.ltx_bibitem')
    const title = said(ref?.querySelectorAll('.ltx_bibblock')[1]).replace(/,?\s+\d{4}[a-z]?\.$/, '').replace(/\.$/, '')
    const link = ref?.querySelector('a[href^="http"]')?.href
    if (text) return post('note', { text, title, link, href: a.href, x, y })
  }
  // "Figure 2" shows you the figure, and leaves you where you were.
  const shown = url.hash && await target(i, url.hash), pic = shown?.closest('figure')?.querySelectorAll('img')
  if (pic?.length === 1) return post('image', { url: pic[0].src, x, y, w: 0, h: 0 })
  if (book.paper && shown && seen) return inspect(shown.closest('figure, table, .ltx_theorem, .ltx_equation') ?? shown)
  return post('jump', { href: a.href })
}
// The words are here even when the page isn't: a link touched on the authors' own, and where one leads.
F.touch = async (b, i, start, end, x, y) => {
  book ??= b
  if (aimed?.i !== i || aimed.book !== book) aimed = { i, book, body: (await parse(i)).body }
  const starts = new Map(walk(aimed.body).nodes.map(n => [n.node, n.at])), middle = (start + end) / 2
  let best = null, near = 14
  for (const a of aimed.body.querySelectorAll('a[href]')) {
    const all = walk(a).nodes
    if (!all.length) continue
    const from = starts.get(all[0].node), to = starts.get(all.at(-1).node) + all.at(-1).node.length
    const off = middle >= from && middle <= to ? 0 : Math.min(Math.abs(from - middle), Math.abs(to - middle))
    if (off < near) { best = a; near = off }
  }
  if (!best) return false
  await follow(best, x, y, false)
  return true
}
F.whereis = async (b, href) => {
  book ??= b
  const url = new URL(href, new URL(book.base, location.href)), bare = url.href.split('#')[0]
  const i = book.spine.findIndex(h => new URL(h, new URL(book.base, location.href)).href === bare)
  if (i < 0) return null
  const el = url.hash && await target(i, url.hash)
  if (!el) return [i, 0]
  const first = walk(el).nodes.find(n => n.node.data.trim())?.node, all = walk(aimed.body).nodes
  return [i, all.find(n => n.node === first)?.at ?? 0]
}
// The figures, tables and equations of one part, each as a place in the text, for finding them on the authors' page.
F.things = async (b, i) => {
  book ??= b
  const body = (await parse(i)).body, s = { i, flow: body, ...walk(body) }
  s.starts = new Map(s.nodes.map(n => [n.node, n.at]))
  const all = [...body.querySelectorAll('figure, .ltx_equation, .ltx_eqn_table, math[display="block"]')].filter(e => !e.querySelector('figure') && !e.parentElement.closest('.ltx_equation, .ltx_eqn_table') && !(e.localName !== 'figure' && e.closest('figure')))
  return all.map(e => {
    const it = excerptOf(e, s), caption = e.localName === 'figure' && e.querySelector('figcaption, caption'), words = caption && walk(caption).nodes.filter(n => n.node.data.trim())
    const from = words?.length ? s.starts.get(words[0].node) : -1
    return { ...it, figure: e.localName === 'figure', picture: !!e.querySelector('img, svg') && !e.querySelector('table'), from, to: from < 0 ? -1 : s.starts.get(words.at(-1).node) + words.at(-1).node.length }
  })
}
// You read on elsewhere, and this page takes it up from there.
F.stand = (section, offset) => { if (here.section !== section || here.offset !== offset) here = { section, col: 0, offset } }

document.addEventListener('click', async e => {
  if (chosen || !getSelection().isCollapsed) { chosen = false; return }
  const s = ready.get(here.section)
  if (!s) return
  const note = e.target.closest('.ltx_note_mark')
  if (note) return post('note', { text: said(note.parentElement.querySelector('.ltx_note_content')), href: '', x: e.clientX, y: e.clientY })
  const a = e.target.closest('a[href]')
  if (a) { e.preventDefault(); return follow(a, e.clientX, e.clientY, true) }
  if (e.target.localName === 'img' && !e.target.classList.contains('formula')) {
    const b = e.target.getBoundingClientRect(), figure = book.paper && e.target.closest('figure')
    return post('image', { url: e.target.src, x: b.x, y: b.y, w: b.width, h: b.height, ...figure && excerptOf(figure, s) })
  }
  if (!held) {
    const from = firstIn(s, here.col), to = firstIn(s, here.col + up), f = corner(s), x = e.clientX - f.left, y = e.clientY - f.top
    const m = marks.find(m => m.section === s.i && m.end > from && m.start < to && linesOf(s, m.start, m.end).some(b => x > b.l - 6 && x < b.r + 6 && Math.abs(y - b.y) <= b.h / 2 + 2))
    if (m) return post('mark', { id: m.id, ...box(s, m) })
  }
  if (book.paper && !held) {
    // Not a formula in the line: there are too many of them to turn a page by.
    const piece = e.target.closest('table') || e.target.closest('.tex.display, math[display="block"]')?.closest('.ltx_equation, .tex, math')
    if (piece) return inspect(piece, s)
  }
  const who = whose(s, e.clientX, e.clientY)
  if (who) return post('name', { ...who, section: s.i, ...box(s, who) })
  // Kindle's map: the top opens the controls, the left edge goes back, everywhere else goes on.
  if (held || e.clientY / innerHeight < .15) return post('tap')
  flip(e.clientX / innerWidth > (up === 2 ? .2 : .27))
})

// One thing at a time: a page turn never lands in the middle of the type being set again.
let last = Promise.resolve(), newest = null
for (const name of ['open', 'look', 'next', 'prev', 'go', 'link', 'flash', 'visible']) {
  const run = F[name]
  F[name] = (...a) => {
    if (name === 'look') newest = a[0]
    return last = last.catch(() => {}).then(async () => {
      if (name === 'look' && a[0] !== newest) return true
      busy++
      try { return await run(...a) } finally { busy-- }
    })
  }
}
window.F = F
window.flip = flip
post('ready')
