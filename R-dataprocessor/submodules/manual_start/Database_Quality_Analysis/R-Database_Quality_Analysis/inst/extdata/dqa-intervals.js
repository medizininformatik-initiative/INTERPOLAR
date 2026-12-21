// Shared by both offline reports. Only a parsed <5 has a null count.
function countLabel(row){
 if(row.low===row.high)return fmt(row.low);
 if(row.low===1&&row.high===4&&row.masked===1)return '<5';
 return fmt(row.low)+'–'+fmt(row.high);
}
function shareLabel(low,high,digits=1){
 if(!Number.isFinite(low)||!Number.isFinite(high))return 'n. b.';
 const percent=x=>(100*x).toLocaleString('de-DE',{minimumFractionDigits:digits,maximumFractionDigits:digits});
 const a=percent(low),b=percent(high);
 return (low===high?a:a===b?'≈ '+a:a+'–'+b)+' %';
}
function rankCounts(a,b){
 return b.low-a.low||b.high-a.high||a.value.localeCompare(b.value,'de');
}
function categoryRows(items,bySite,metadata=[]){
 const grouped=new Map(),sites=new Map(metadata.filter(r=>r.total_lower>0).map(r=>[r.site,r]));
 let totalLow=0,totalHigh=0,possible=0,extra=0,masks=0;
 for(const site of sites.values()){
  const cap=Math.min(4,site.other_upper);
  possible+=cap;
  extra+=Math.max(0,cap-site.other_lower);
  totalLow+=site.total_lower;
  totalHigh+=site.total_upper;
  masks+=site.masked_groups;
 }
 for(const item of items){
  const key=JSON.stringify([bySite?item.site:null,item.value]),site=sites.get(item.site);
  const other=item.information_class==='Unterdrückte Kleingruppe';
  if(!grouped.has(key)){
   const infer=!bySite&&!other;
   grouped.set(key,{site:bySite?item.site:null,value:item.value,low:0,high:infer?possible:0,
    denominatorLow:bySite?site?.total_lower:totalLow,denominatorHigh:bySite?site?.total_upper:totalHigh,
    extra:infer?extra:0,masked:0,groups:bySite?site?.masked_groups:masks,other});
  }
  const row=grouped.get(key);
  // A published category cannot also be hidden at the same site.
  if(!bySite&&!other&&site){
   const cap=Math.min(4,site.other_upper);
   row.high-=cap;
   row.extra-=Math.max(0,cap-site.other_lower);
  }
  row.low+=item.count??1;
  row.high+=item.count??4;
  if(item.count===null)row.masked++;
 }
 for(const row of grouped.values()){
  if(row.denominatorLow>0){
   // For Other itself, hidden counts increase numerator and denominator together.
   row.shareLow=row.low/(row.other?row.denominatorLow:row.denominatorHigh);
   row.shareHigh=row.high/(row.other?row.denominatorHigh:row.denominatorLow+row.extra);
  }
 }
 return [...grouped.values()].sort(rankCounts);
}
function countTooltip(r){
 if(!r)return '';
 return esc(r.value)+'<br>Häufigkeit '+esc(countLabel(r))+'<br>Anteil '+shareLabel(r.shareLow,r.shareHigh,4)
  +'<br>Maskierte Gruppen im Nenner '+fmt(r.groups)+(r.detail?'<br>'+r.detail:'');
}
function countBars(rows,name,color,legend){
 const common={type:'bar',orientation:'h',name,y:rows.map((r,i)=>String(i)),legendgroup:name,
  customdata:rows.map(countTooltip),hovertemplate:'%{customdata}<extra>%{fullData.name}</extra>'};
 const traces=[{...common,x:rows.map(r=>r?.low??null),showlegend:legend,marker:{color}}];
 if(rows.some(r=>r&&r.low!==r.high)){
  traces.push({...common,x:rows.map(r=>r&&r.low!==r.high?r.high-r.low:null),showlegend:false,marker:{color,opacity:.32}});
 }
 return traces;
}
function categoryPlot(items,metadata,bySite,limit,colors,frequencies=categoryRows(items,bySite,metadata)){
 const totals=bySite?categoryRows(items,false,metadata):frequencies,top=totals.slice(0,limit);
 if(!top.length)return {traces:[],top,size:0};
 const traces=[];
 if(bySite){
  const groups=new Map();
  for(const row of frequencies){
   if(!groups.has(row.site))groups.set(row.site,new Map());
   groups.get(row.site).set(row.value,row);
  }
  for(const [i,site] of metadata.entries()){
   const values=groups.get(site.site);
   if(!values&&!(site.other_upper>0))continue;
   const rows=top.map(r=>{
    const found=values?.get(r.value);
    if(found||r.other||!(site.total_lower>0))return found;
    const high=Math.min(4,site.other_upper);
    return {value:r.value,low:0,high,groups:site.masked_groups,shareLow:0,
     shareHigh:high/(site.total_lower+Math.max(0,high-site.other_lower))};
   });
   traces.push(...countBars(rows,site.site,colors[i%colors.length],true));
  }
 }else if(top.length)traces.push(...countBars(top,'Gesamt',colors[0],false));
 return {traces,top,size:totals.length};
}
const intervalNote='Der helle Balkenabschnitt zeigt die mögliche zusätzliche Häufigkeit. Eine unterdrückte Kleingruppe (<5) umfasst 1 bis 4 Werte. Eine Kategorie kann in Other je Standort bis zu 4 weitere Werte haben. Obergrenzen sind nicht addierbar.';
