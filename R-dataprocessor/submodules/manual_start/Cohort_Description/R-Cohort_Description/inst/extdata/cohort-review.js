// Embedded only in a review. All values come from the supplied local export.
const reviewKinds = { T: 'Text', D: 'Definition', C: 'Berechnung', NEW: 'Neu', A: 'Analog' };
const reviewTabs = document.querySelector('#cohort-tabs');
const reviewData = {};
let reviewScope = 'local';
let reviewNotes = false;
document.title = document.querySelector('h1').textContent = 'Biometrie · Kohortenbeschreibung';
document.head.appendChild(document.createElement('style')).textContent = `
#cohort-tabs{align-items:center;font-size:.88rem}
#cohort-tabs select{width:auto;margin:0}
#cohort-tabs span{padding:4px 8px;border-radius:4px}
[data-kind=A]{--shade:#e8e2f6}
[data-kind=T]{--shade:#d6edff}
[data-kind=D]{--shade:#fff1a8}
[data-kind=C]{--shade:#ffe0b2}
[data-kind=NEW]{--shade:#cdeed8}
#cohort-tabs span[data-kind],tbody tr td[data-kind]{background:var(--shade);color:#142d34}
td[data-kind]::before{content:attr(data-kind);font-weight:bold;font-size:.72rem;float:left;margin-right:4px}
tbody td[data-changes]{box-shadow:inset 4px 0 #347780}
td[data-changes]::after{content:attr(data-changes);display:block;margin-left:4.7ch;font-weight:600;font-size:.8rem;color:#764000}
.table:not(.notes) table{min-width:104rem}
.table.wide-plan table{min-width:82rem}
.table:not(.notes) td:not(:first-child){overflow-wrap:normal;font-variant-numeric:tabular-nums}
.table:not(.notes) th{overflow-wrap:normal}
.table:not(.notes) td.has-comment .comment-marker{display:inline-block}
.table:not(.notes) .group-heading td:first-child{font-weight:650}
.table:not(.notes) th:first-child,.table:not(.notes) td:first-child{width:clamp(12rem,24vw,22rem)}
#cohort-tabs button[data-notice]::after{content:attr(data-notice);margin-left:.5em;background:#fff1a8;color:#354247;padding:0 4px;border-radius:4px}
#tooltip{max-height:85vh;overflow:auto}
.table.notes table{min-width:40rem}
.table.notes td,.table.notes th{text-align:left;white-space:pre-line}
.table.notes td:first-child,.table.notes th:first-child{width:7rem}
td.planned::after{content:"·";font-weight:700;color:#477078}

#review-caption{font-size:.9rem;margin:0 0 6px}
#comment-value{white-space:pre-line}
`;
const caption = document.createElement('p');
caption.id = 'review-caption';
viewport.before(caption);
const tabs = {};
for (const [scope, label] of [
  ['local', 'Lokal'],
  ['global', 'INTERPOLAR-weit']
]) {
  const button = (tabs[scope] = reviewTabs.appendChild(document.createElement('button')));
  button.textContent = label;
  button.onclick = () => {
    reviewScope = scope;
    reviewNotes = false;
    render();
  };
}
const notesButton = reviewTabs.appendChild(document.createElement('button'));
notesButton.textContent = 'Hinweise & Regeln';
notesButton.onclick = () => {
  reviewNotes = !reviewNotes;
  render();
};
const changeFilter = reviewTabs.appendChild(document.createElement('select'));
changeFilter.setAttribute('aria-label', 'Änderungen filtern');
changeFilter.add(new Option('Alle Zeilen', ''));
changeFilter.add(new Option('Nur Änderungen', '*'));
changeFilter.add(new Option('Änderungen ohne Wiederholungen', 'first'));
for (const [kind, label] of Object.entries(reviewKinds)) {
  changeFilter.add(new Option('Nur ' + label, kind));
  const tag = reviewTabs.appendChild(document.createElement('span'));
  tag.dataset.kind = kind;
  tag.textContent = kind === 'NEW' ? 'NEW · Neu' : kind + ' · ' + label;
}
changeFilter.onchange = () => render();
document.querySelector('#comment-summary + p').textContent =
  'Die CSV enthält Definitionen und Kommentare ohne Ergebniswerte. Prüfe den Freitext vor der Weitergabe auf vertrauliche Angaben.';

function reviewChanges(row, meta, columns, local, notes) {
  const changes = new Map();
  if (notes) {
    meta.forEach((kind, i) => {
      if (kind) changes.set(columns[i + 1], kind);
    });
  } else if (row[19] === 'NEW') {
    columns.forEach((col) => {
      if (!col || row[col] === 'x') changes.set(col, 'NEW');
    });
  } else if (row[19]) {
    const start = local ? 1 : 4;
    for (const tag of row[19].split(/, */)) {
      const [key, kind] = tag.split(':');
      if (key === 'Characteristic') {
        changes.set(0, kind);
        continue;
      }
      if (key === 'Value') {
        for (const c of columns) {
          if (c >= (local ? 7 : 9) && row[c] === 'x') changes.set(c, kind);
        }
        continue;
      }
      const index = ['Missing', 'N', 'n'].indexOf(key);
      if (index >= 0 && !local && row[start + index] !== 'x') continue;
      changes.set(
        index < 0 ? columns.find((c) => reviewData[local ? 'local' : 'global'].current[3][c] === key) : start + index,
        kind
      );
    }
  }
  return changes;
}

// Excel coordinates below are zero-based. The global placeholder represents
// the subgroup block defined by its parent, not a row of local observations.
function reviewRule(matrix, index, col, local, notes) {
  const row = matrix[index];
  if (!row?.[0] && !notes) return '';
  if (notes || !col || index === 3 || (!local && col < 4)) return row[col];
  const start = local ? 1 : 4;
  const offset = local ? 16 : 14;
  const definition = !local && row[0].startsWith('[…]') ? matrix[index - 1] : row;
  if (row[col] !== 'x') return 'Keine Ausgabe vorgesehen.';
  if (col < start + 3) return definition[offset + col - start] || '';
  const header = matrix[3][col];
  const statistic = columnNotes.get(header) || header;
  const scope = local ? [] : [col === 7 ? matrix[6][12] : matrix[13][13]];
  const detail = /Proportion/.test(header)
    ? [
        definition[offset + 1],
        definition[offset + 2],
        ...(local ? [matrix[9][15], matrix[10][15], matrix[11][15]] : [])
      ]
    : [definition[offset + 2], local && matrix[12][15]];
  if (local && col >= 12) return [statistic, matrix[23][15], definition[offset + 2]].filter(Boolean).join('\n');
  return [statistic, ...scope, ...detail].filter(Boolean).join('\n');
}

// Only collapse identical calculation changes. The min/max export threshold
// is shared across metrics. Other rules must match within the same metric.
function analogousChanges(changes, first, old, current, i) {
  const links = new Map();
  const row = current[i];
  for (const [col, kind] of changes) {
    if (kind !== 'C' || !row[23]) continue;
    const field = col < 4 ? col + 15 : 18;
    const rule = (r) => r[field].replace(/ Restrict this row to [^.]+\.$/, '');
    const thresholdOnly = col >= 12 && old[i][field] === row[field] && old[i][col] === row[col];
    const key = JSON.stringify([col, old[i][col], row[col], thresholdOnly
      ? [old[23][15], current[23][15]]
      : [row[23], rule(old[i]), rule(row)]]);
    if (first.has(key)) {
      links.set(col, first.get(key));
      changes.set(col, 'A');
    } else first.set(key, i + 1);
  }
  return links;
}

function reviewCaption(info) {
  const kind = info.kind;
  const caveat =
    (kind === 'C' || info.analog) && !info.notes
      ? 'Geänderte Regel. Ein angezeigter Wert stammt aus 2.3.0.'
      : kind === 'D'
        ? 'Fachliche Bedeutung prüfen.'
        : '';
  return [
    info.analog || reviewKinds[kind],
    caveat,
    '2.4.0 · V21 · Entwurf\n' + (info.current || '—'),
    (kind || info.old !== info.current) &&
      'V20 · ' +
        (info.scope === 'local' ? '2.3.0' : 'Planungsstand') +
        '\n' +
        (info.old || 'Noch nicht vorgesehen.')
  ]
    .filter(Boolean)
    .join('\n---\n');
}

async function renderReview(view, version) {
  const scope = reviewScope;
  const local = scope === 'local';
  const notes = reviewNotes;
  const sheet = report.review[scope];
  const status = document.querySelector('#status');
  status.textContent = 'Ansicht wird geladen …';
  reviewData[scope] ??= await decodeRows(sheet);
  const values = local && !notes ? await decodeRows(view) : null;
  if (version !== selectionVersion) return;
  const { current, meta } = reviewData[scope];
  for (const key of Object.keys(tabs)) tabs[key].setAttribute('aria-pressed', key === scope);
  notesButton.setAttribute('aria-pressed', notes);
  const notices = meta.filter((pair) => pair.some(Boolean)).length;
  if (notices) notesButton.dataset.notice = notices;
  else delete notesButton.dataset.notice;
  if (!values) document.querySelector('#selection').textContent = sheet.sheet;
  for (const id of ['period', 'ward', 'file-integrity', 'run']) {
    const element = document.getElementById(id);
    element.style.display = values ? '' : 'none';
  }
  document.querySelector('.filters').hidden = !local || notes;
  document.querySelector('#plausibility').hidden = !values;
  comparison.hidden = true;
  viewport.classList.toggle('notes', notes);
  viewport.classList.toggle('wide-plan', !notes && !local);
  caption.textContent = notes
    ? 'Regeln der V21 · Geänderte Texte mit der Maus oder Tastatur vergleichen.'
    : local
      ? 'Werte aus 2.3.0 · Definitionen für 2.4.0 (V21). A = gleiche Änderung wie in der angegebenen Zeile. Keine Neuberechnung.'
      : 'Blatt 3 · Planung für 2.4.0. Leere Felder mit Punkt sind vorgesehen. Keine standortübergreifenden Ergebnisse. ' +
        current[3][3];
  const head = document.querySelector('thead');
  const body = document.querySelector('tbody');
  head.replaceChildren();
  body.replaceChildren();
  viewport.scrollTo(0, 0);
  const fragment = document.createDocumentFragment();
  const selection = values ? view.selection : {};
  const filter = changeFilter.value;
  for (const entry of reviewRows(scope, notes, filter)) {
    const { i, row, header, columns, changes, links, label } = entry;
    const tr = header ? head.insertRow() : fragment.appendChild(document.createElement('tr'));
    if (!header) tr.dataset.excelRow = i + 1;
    if (!header && !notes && !row.slice(local ? 1 : 4, local ? 14 : 11).includes('x'))
      tr.className = 'group-heading';
    for (const col of columns) {
      const cell = tr.appendChild(document.createElement(header ? 'th' : 'td'));
      const target = reviewCell(entry, col);
      const { column: title, review: info } = target;
      const kind = info.kind;
      let value = '';
      if (header) value = title;
      else if (!col) value = notes ? '' : filter ? label : row[0];
      else if (notes || (!local && col < 4)) value = row[col];
      else if (local) value = formatCell(values[i - 4][col], title);
      cell.textContent = value;
      if (!header && !col) {
        cell.prepend(rowNumber(i + 1));
        if (links.size && links.size === changes.size) {
          cell.dataset.changes = 'Analog zu Zeile ' + [...new Set(links.values())].join(', ');
        } else if (!notes && changes.size && !kind) {
          cell.dataset.changes = [...changes.keys()]
            .map((c) => current[3][c].replace(' [unweighted]', ''))
            .join(' · ');
        }
      }
      if (notes && !col) continue;
      if (!local && !notes && !header && row[col] === 'x') cell.classList.add('planned');
      if (kind) cell.dataset.kind = kind;
      const heading = header ? title : [label, col && title].filter(Boolean).join(' · ');
      if (kind || header || !col || notes || row[col] === 'x' || value) {
        setTooltip(cell, heading, header ? columnNotes.get(title) || title : reviewCaption(info));
      }
      target.selection = selection;
      commentable(cell, target);
    }
  }
  body.append(fragment);
  updateProgress();
  status.textContent = body.rows.length ? '' : 'Keine passenden Änderungen in dieser Ansicht.';
  if (values) showFindings(view, body);
}

// Rendering and CSV import must resolve the same cells, including hidden rows
// and references to the first occurrence of an analogous change.
function* reviewRows(scope, notes, filter = '') {
  const local = scope === 'local';
  const { old, current, meta } = reviewData[scope];
  const resultColumns = local ? Array.from({ length: 14 }, (_, i) => i) : [0, 1, 2, 4, 5, 6, 7, 8, 9, 10];
  const columns = notes ? (local ? [0, 14, 15] : [0, 12, 13]) : resultColumns;
  const first = new Map();
  const indices = Array.from({ length: current.length - 4 }, (_, i) => i + 4);
  if (notes) indices.unshift(1, 2);
  for (const i of [3, ...indices]) {
    const row = current[i];
    const header = i === 3;
    if (notes && !columns.slice(1).some((col) => row[col])) continue;
    const changes = header ? new Map() : reviewChanges(row, meta[i], columns, local, notes);
    const links = local && !notes ? analogousChanges(changes, first, old, current, i) : new Map();
    if (!header && filter) {
      const match = filter === '*' ? changes.size : filter === 'first'
        ? changes.size > links.size : [...changes.values()].includes(filter);
      if (!match) continue;
    }
    const path = [report.review[scope].sections[i + 1]].flat().filter(Boolean);
    const label = notes ? row[columns[1]] || row[columns[2]] : [...new Set(path)].join(' · ') || row[0];
    const section = !header && (notes || (row[0] && path.length <= 1));
    yield { scope, notes, i, row, header, columns, changes, links, label, section };
  }
}

function reviewAddress({ i, header }, col) {
  return String.fromCharCode(65 + col) + (header && !col ? 1 : i + 1);
}

function reviewCell(entry, col) {
  const { scope, notes, i, row, header, changes, links, label } = entry;
  const local = scope === 'local';
  const { old, current } = reviewData[scope];
  const title = col ? current[3][col] : notes ? 'Zeile' : 'Characteristic';
  const address = reviewAddress(entry, col);
  let id = local && row[23] ? row[23] : (local ? 'L-' : 'MA-') + (i + 1);
  if (notes) id = 'REGEL-' + address;
  return {
    type: header ? 'Spaltenkopf' : notes ? 'Hinweis' : col ? 'Datenzelle' : 'Merkmal',
    section: entry.section && col === entry.columns[notes ? 1 : 0],
    row: header ? '' : i + 1,
    column: title,
    review: {
      sheet: report.review[scope].sheet,
      scope, notes, address,
      kind: changes.get(col),
      analog: links.has(col) ? 'Analog zu Zeile ' + links.get(col) + ' · ' + title : '',
      label: header ? title : label,
      id: header ? '' : id,
      current: header ? title : reviewRule(current, i, col, local, notes),
      old: header ? title : reviewRule(old, i, col, local, notes)
    }
  };
}

async function revealReviewComment(target) {
  reviewScope = target.review.scope;
  reviewNotes = target.review.notes;
  changeFilter.value = '';
  await render(0, target.selection);
}

function reviewCommentHeader(selectionHeaders) {
  return ['Vorlagen', 'Blatt', 'Zelle', 'Merkmalskennung', 'Merkmal', 'Spalte', 'Änderung',
    'V20', 'V21', ...selectionHeaders, 'Kommentar'];
}

function reviewCommentFields(target, selection) {
  const r = target.review;
  return ['2.3.0 V20 / 2.4.0 V21', r.sheet, r.address, r.id, r.label, target.column,
    r.analog || reviewKinds[r.kind] || 'Unverändert', r.old, r.current, ...selection];
}

async function reviewCommentCells(rows) {
  const cells = new Map();
  for (const [scope, sheet] of Object.entries(report.review)) {
    const wanted = new Set(rows.filter(row => row.sheet === sheet.sheet).map(row => row.address));
    if (!wanted.size) continue;
    reviewData[scope] ??= await decodeRows(sheet);
    for (const notes of [false, true]) {
      for (const entry of reviewRows(scope, notes)) {
        for (const col of entry.columns) {
          if (notes && !col) continue;
          const address = reviewAddress(entry, col);
          if (wanted.has(address)) cells.set(sheet.sheet + '!' + address, reviewCell(entry, col));
        }
      }
    }
  }
  return cells;
}
