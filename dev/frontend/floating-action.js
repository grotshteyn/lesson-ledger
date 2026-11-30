/** Shared overview action. Attributes are internal static event hooks. */
export function floatingAction(label,hook,disabled=false,shortLabel=label){
 const safe=String(label).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
 const short=String(shortLabel).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
 const icons={
  Schüler:'<path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2"/><circle cx="9" cy="7" r="4"/><path d="M19 8v6m-3-3h6"/>',
  Stunde:'<rect x="3" y="5" width="18" height="16" rx="2"/><path d="M16 3v4M8 3v4M3 10h18M12 13v5m-2.5-2.5h5"/>',
  Rechnung:'<path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8zM14 2v6h6M12 12v6m-3-3h6"/>'
 };
 const icon=Object.hasOwn(icons,shortLabel)?icons[shortLabel]:'<path d="M12 5v14M5 12h14"/>';
 return '<button type="button" class="ll-fab" '+hook+' aria-label="'+safe+'" title="'+safe+'"'+(disabled?' disabled':'')+'><svg width="26" height="26" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true" focusable="false">'+icon+'</svg><span>'+short+'</span></button>';
}
