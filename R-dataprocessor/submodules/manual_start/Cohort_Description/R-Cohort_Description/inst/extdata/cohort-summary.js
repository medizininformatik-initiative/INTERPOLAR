// Display the workbook columns as supplied by R. No statistical calculations here.
if (report.tables) {
  const tabs = document.querySelector('#cohort-tabs');
  const panel = document.querySelector('#cohort-summary');
  const filters = panel.querySelector('form');
  const grid = panel.querySelector('.table');
  const count = panel.querySelector('output');
  const search = panel.querySelector('input');
  const back = panel.querySelector('.back');
  const next = panel.querySelector('.next');
  const labels = {
    Characteristic:'Merkmal', site:'Standort', ward:'Station', status:'Status', archive:'Lieferung',
    source:'Datenquelle', phase:'Studie', fas:'FAS', excel_row:'Excel-Zeile', subgroup:'Untergruppe',
    K_expected:'Erwartete Standorte', K:'Beitragende Standorte', sites:'Standorte', missing:'Fehlend',
    proportion:'Anteil', mean:'Mittelwert', sd:'Standardabweichung', definition:'Definition',
    median_value:'Standortmedian', variance:'Schätzvarianz', bootstrap_valid:'Gültige Ziehungen',
    reason:'Beitrag', weight:'Gewicht', location:'Medianlage', tau2:'τ²',
    lower:'95 %-KI unten', upper:'95 %-KI oben', method_status:'Methodenstatus',
    count_status:'Fallzahl', mean_status:'Mittelwertstatus', sd_status:'SD-Status',
    proportion_status:'Anteilsstatus', quantiles_and_ci:'Quantile und KI', period:'Zeitraum',
    windows:'Zeiträume', versions:'Analyseversionen', cutoff:'Stichtag', release_status:'Freigabe',
    analysis_version:'Analyseversion', config_version:'Konfigurationsversion', data_version:'Datenversion',
    metric:'Merkmals-ID', compact_row:'Vorlagenzeile', level:'Ebene', delivery_hash:'SHA-256',
    label:'Bezeichnung', reported:'Geliefert', duplicated_site:'Mehrere Standortwerte',
    file:'Datei', definition_status:'Definitionsstatus'
  };
  const views = {
    single:['Einzelstandorte'],
    Standortvergleich:['Standortvergleich','Standort- und Stationswerte je Merkmal. Der direkte Zeilenvergleich steht unter Einzelstandorte zur Verfügung.'],
    Gesamtkohorte:['Gesamtkohorte','Nur freigegebene Standortgesamtwerte. Ein Strich kennzeichnet nicht verfügbare oder nicht anwendbare Angaben.'],
    SAP_Medianen_MA:['Metaanalyse','Standortmediane und Gewichte je Merkmal. Die gemeinsame Medianlage ist kein Median aller Einzelfälle.'],
    Lieferumfang_Pruefung:['Lieferübersicht','Lieferstatus und Ausschlussgründe je Standort und Merkmal.']
  };
  let active, data, columns, matches, offset;
  const size = 100;
  const number = new Intl.NumberFormat('de-DE', {maximumSignificantDigits: 10});
  const selections = new Map();
  function draw() {
    grid.replaceChildren();
    grid.scrollTop = 0;
    count.textContent = matches.length ? (offset + 1) + '–' + Math.min(matches.length, offset + size) + ' von ' + matches.length : 'Keine Treffer';
    back.disabled = offset === 0;
    next.disabled = offset + size >= matches.length;
    const table = document.createElement('table');
    const header = table.createTHead().insertRow();
    for (const key of columns) {
      const th = document.createElement('th');
      th.textContent = labels[key] ?? key;
      header.append(th);
    }
    const body = table.createTBody();
    for (const index of matches.slice(offset, offset + size)) {
      const row = body.insertRow();
      for (const key of columns) {
        const cell = row.insertCell();
        const value = data[key][index];
        cell.textContent = typeof value === 'number' ? number.format(value) : value === true ? 'Ja' : value === false ? 'Nein' : value || '–';
        if (typeof value === 'number') cell.title = String(value);
      }
    }
    grid.append(table);
  }
  function filter() {
    offset = 0;
    const query = search.value.trim().toLocaleLowerCase('de');
    const selected = [...selections].filter(([,select]) => select.value);
    matches = [];
    for (let i = 0; i < data[columns[0]].length; i++) {
      if (selected.some(([key,select]) => data[key][i] !== select.value)) continue;
      if (query && !columns.some(key => String(data[key][i] ?? '').toLocaleLowerCase('de').includes(query))) continue;
      matches.push(i);
    }
    draw();
  }
  async function show(key) {
    active = key;
    for (const button of tabs.children) button.setAttribute('aria-pressed', button.dataset.view === key);
    const single = key === 'single';
    document.querySelector('.results').hidden = !single;
    document.querySelector('.filters').hidden = !single;
    panel.hidden = single;
    if (single) {
      window.dispatchEvent(new Event('resize'));
      return;
    }
    grid.replaceChildren();
    filters.replaceChildren();
    panel.querySelector('p').textContent = views[key][1];
    panel.querySelector('.paging').hidden = true;
    count.textContent = 'Wird geladen …';
    try {
      const result = await decodeRows(report.tables[key]);
      if (active !== key) return;
      data = result;
      if (data.Status) {
        count.textContent = data.Status[0] + ' · Gründe siehe Lieferübersicht';
        return;
      }
      const first = ['Characteristic','excel_row','subgroup','site','ward','K_expected','K','N','n','missing',
        'proportion','mean','sd','median_value','weight','location','lower','upper','tau2','status','reason','source','phase','fas'];
      columns = [...new Set([...first.filter(field => field in data), ...Object.keys(data)])];
      selections.clear();
      for (const field of ['source','phase','fas','site','ward','status']) {
        if (!data[field]) continue;
        const select = document.createElement('select');
        select.add(new Option('Alle', ''));
        for (const value of new Set(data[field].filter(Boolean))) select.add(new Option(value, value));
        const label = document.createElement('label');
        label.append(labels[field], select);
        filters.append(label);
        selections.set(field, select);
      }
      search.value = '';
      grid.scrollLeft = 0;
      panel.querySelector('.paging').hidden = false;
      filter();
    } catch (error) {
      if (active === key) count.textContent = 'Tabelle konnte nicht geladen werden. ' + error.message;
    }
  }
  filters.onchange = filter;
  filters.onsubmit = event => event.preventDefault();
  search.oninput = filter;
  back.onclick = () => { offset -= size; draw(); };
  next.onclick = () => { offset += size; draw(); };
  for (const [key,[title]] of Object.entries(views)) {
    const button = document.createElement('button');
    button.dataset.view = key;
    button.textContent = title;
    button.onclick = () => show(key);
    tabs.append(button);
  }
  show('single');
}
