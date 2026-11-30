/** Shared overview action. Attributes are internal static event hooks. */
export function floatingAction(label,hook,disabled=false,shortLabel=label){
 const safe=String(label).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
 const short=String(shortLabel).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
 return '<button type="button" class="ll-fab" '+hook+' aria-label="'+safe+'" title="'+safe+'"'+(disabled?' disabled':'')+'><svg width="26" height="26" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true" focusable="false"><path d="M12 5v14M5 12h14"/></svg><span>'+short+'</span></button>';
}
