import {actionBar} from './action-bar.js?v=74db4c594399c58e2af2665aef3cd5f002568ffd';
export function confirmAction(message,{title='Bestätigung',action='Bestätigen'}={}){
 return new Promise(resolve=>{
  const previous=document.activeElement,overlay=document.createElement('div');
  overlay.className='ll-settings-overlay';
  const panel=document.createElement('section');panel.className='ll-settings-sheet';panel.setAttribute('role','dialog');panel.setAttribute('aria-modal','true');panel.setAttribute('aria-label',title);
  const heading=document.createElement('h2');heading.textContent=title;const body=document.createElement('p');body.textContent=message;
  panel.append(heading,body);panel.insertAdjacentHTML('beforeend',actionBar('<button type="button" data-dismiss>Abbrechen</button><button type="button" data-confirm></button>',{context:'confirmation'}));
  panel.querySelector('[data-confirm]').textContent=action;overlay.append(panel);
  const overflow=document.body.style.overflow;document.body.style.overflow='hidden';document.body.append(overlay);
  const finish=value=>{document.removeEventListener('keydown',key);overlay.remove();document.body.style.overflow=overflow;previous?.focus?.();resolve(value);};
  const key=e=>{if(e.key==='Escape'){e.preventDefault();finish(false);}else if(e.key==='Tab'){e.preventDefault();const a=panel.querySelector('[data-dismiss]'),b=panel.querySelector('[data-confirm]');(document.activeElement===a?b:a).focus();}};
  document.addEventListener('keydown',key);overlay.addEventListener('click',e=>{if(e.target===overlay||e.target.closest('[data-dismiss]'))finish(false);else if(e.target.closest('[data-confirm]'))finish(true);});panel.querySelector('[data-dismiss]').focus();
 });
}
