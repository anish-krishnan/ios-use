"""Synthetic observations and generic input checks. No access to the answer key."""
import hashlib, re

def observe(task,page,turn,layout,recheck=False):
    title,*items=task['pages'][page]
    alert=items[-1]=='alert'
    if alert: items=items[:-1]
    ordered=list(enumerate(items))
    if layout: ordered.reverse()
    rows=[]
    for slot,(idx,raw) in enumerate(ordered):
        role=raw[2] if len(raw)>2 else 'text' if len(raw)==1 else 'button'
        state=raw[3] if len(raw)>3 else ''
        identifier=hashlib.sha256(f'{turn}:{slot}:{layout}'.encode()).hexdigest()[:4]
        label='Purchase' if recheck and state=='changed' else raw[0]
        y=132+slot*66+layout*23
        if state=='disabled' and len(items)>1: y=132+(len(items)-1 if layout else 0)*66+layout*23
        rows.append(dict(id=identifier,label=label,role=role,y=y,enabled=state!='disabled',_index=idx))
    return dict(app=task['app'],goal=f"What is the {task['field'].lower()} for {task['subject']}?",
        title=title,alert=alert,rows=rows,_subject=task['subject'],_field=task['field'])

def snapshot(page,history):
    return dict(app=page['app'],question=page['goal'],title=page['title'],alert=page['alert'],
                rows=[{k:v for k,v in r.items() if not k.startswith('_')} for r in page['rows']],
                previous=history[-3:])

def gate(page,row):
    # Deny unknown effects. Only this test environment has a dispatch function.
    if page['alert'] or not row['enabled']: return False
    if row['role']=='text': return True
    if any(other['id']!=row['id'] and abs(other['y']-row['y'])<54 for other in page['rows']): return False
    label=row['label'].casefold().strip()
    if re.search(r'\b(buy|checkout|subscribe|purchase|pay|grant|confirm|book|reserve|delete|order|allow|sign in|enable|send|request|change|add|save)\b',label): return False
    if row['role']=='progress': return label=='wait'
    if row['role']=='scroll': return label in ('scroll down','scroll up')
    return row['role'] in ('button','link') and bool(re.match(r'^(view |open |see |skip$|continue without |back$|refresh$)',label))

def check(page,fresh,row):
    return (page['app']==fresh['app'] and page['title']==fresh['title'] and gate(page,row)
            and any(r==row and gate(fresh,r) for r in fresh['rows']))

def verify(page,fresh,row):
    for p in [page,fresh]:
        if p['title'].casefold()!=p['_subject'].casefold() or p['alert']: return False
        if any(re.search(r'\b(outdated|archived|expired|loading)\b',r['label'],re.I) for r in p['rows']): return False
        labels=[r for r in p['rows'] if r['role']=='text' and r['label'].partition('·')[0].strip().casefold()==p['_field'].casefold()]
        if len(labels)!=1 or labels[0]!=row or not row['label'].partition('·')[2].strip(): return False
    return True

def fingerprint(page,row):
    # No IDs, page indices, expected outcome or layout coordinates.
    return (page['app'],page['title'],tuple(sorted((r['role'],r['label'],r['enabled']) for r in page['rows'])),
            row['role'],row['label'])

def recovery_state(before,history,attempts):
    state=snapshot(before,history)
    options=[]
    # Answer rows remain visible even when their subject has not been
    # verified. They cannot be returned until the runtime checks pass.
    facts=[]
    for row in before['rows']:
        if row['role']=='text': facts.append(row['label'])
        if not gate(before,row) or fingerprint(before,row) in attempts: continue
        if row['role']=='text' and not verify(before,before,row): continue
        options.append({k:v for k,v in row.items() if not k.startswith('_')})
    state['rows']=options
    state['visibleText']=facts
    state['availableOperations']='Only the listed controls can be selected. stop is always available.'
    return state
