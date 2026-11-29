import os, pathlib, json, re
target=os.environ['TARGET']
assert target in ('dev','prod')
dev=target=='dev'
root=pathlib.Path('build')
info=('DEV' if dev else 'PROD')+' · v0.1.0 · Build '+os.environ['BUILD']+' · '+os.environ['SHA'][:7]
configs=json.loads("{\"dev\":{\"dev\":true,\"url\":\"https://spfhhvkizyeyfjeulqsc.supabase.co\",\"key\":\"sb_publishable_p2vBIdBboeOeZ5mVsBnMqg_THORQh4R\",\"storagePrefix\":\"ll-dev\",\"invoicePendingKey\":\"lesson-ledger-dev:invoice-pending:v1\",\"buildInfo\":\"\"},\"prod\":{\"dev\":false,\"url\":\"https://zcszskoegwgcjgqsfmfx.supabase.co\",\"key\":\"sb_publishable_7U5badP6_IAFBOOYKNNF6A_ZW4XqSK0\",\"storagePrefix\":\"ll\",\"invoicePendingKey\":\"lesson-ledger:invoice-pending:v1\",\"buildInfo\":\"\"}}")
cfg=configs[target]
cfg['buildInfo']=info
(root/'frontend/environment.js').write_text('export const environment=Object.freeze('+json.dumps(cfg,ensure_ascii=False)+');\n')
p=root/'index.html'
s=p.read_text()
assert s.count('DEV · v0.1.0 · Build lokal')==1
if dev:
    s=s.replace('DEV · v0.1.0 · Build lokal',info)
else:
    s,n=re.subn(r'<style>\.ll-dev\{.*?</style>','',s)
    assert n==1
    s=s.replace('<body class="ll-dev">','<body>')
    s,n=re.subn(r'<footer id="ll-dev-footer">.*?</footer>','',s)
    assert n==1
p.write_text(s)
