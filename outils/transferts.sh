#!/usr/bin/env bash
# Transferts Consulteam : plateforme (consulteam-academy) -> supports (consulteam-supports).
#
# Usage :
#   outils/transferts.sh verifier  <code>                 contrôle les PDF sources et la cohérence (aucune écriture)
#   outils/transferts.sh supports  <code> [options]       copie les PDF, met à jour registre, index et README
#   outils/transferts.sh academy   <code> [options]       commit et push de sessions/<code> dans consulteam-academy
#   outils/transferts.sh tout      <code> [options]       verifier + academy + supports
#
# Options :
#   --titre "..."      intitulé (défaut : repris du registre existant)
#   --dates "..."      dates affichées (défaut : repris du registre existant)
#   --fin AAAA-MM-JJ   dernier jour (classe la carte dans « Sessions à venir » ; défaut : repris de la carte existante)
#   --note "..."       ligne ajoutée au README
#   --push             pousse sur origin/main (sinon commit local seulement)
#   --dry-run          affiche ce qui serait fait, sans rien écrire
# Variables : ACADEMY_DIR (défaut ../consulteam-academy), SUPPORTS_DIR (défaut : ce dépôt),
#             TRAILERS (lignes d'attribution ajoutées aux commits).
set -euo pipefail
SUPPORTS_DIR="${SUPPORTS_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
ACADEMY_DIR="${ACADEMY_DIR:-$(cd "$SUPPORTS_DIR/../consulteam-academy" 2>/dev/null && pwd || true)}"
BASE_SUP="https://ben2flandre-coder.github.io/consulteam-supports"
BASE_ACA="https://ben2flandre-coder.github.io/consulteam-academy"
die(){ echo "ERREUR : $*" >&2; exit 1; }
cmd="${1:-}"; code_in="${2:-}"; shift 2 2>/dev/null || true
[[ -n "$cmd" && -n "$code_in" ]] || { sed -n '2,22p' "$0"; exit 2; }
low="$(echo "$code_in" | tr 'A-Z' 'a-z')"; up="$(echo "$code_in" | tr 'a-z' 'A-Z')"
TITRE="";DATES="";FIN="";NOTE="";PUSH=0;DRY=0
while [[ $# -gt 0 ]]; do case "$1" in
  --titre) TITRE="$2";shift 2;; --dates) DATES="$2";shift 2;; --fin) FIN="$2";shift 2;;
  --note) NOTE="$2";shift 2;; --push) PUSH=1;shift;; --dry-run) DRY=1;shift;; *) die "option inconnue : $1";; esac; done
SRC="$ACADEMY_DIR/sessions/$low"
run(){ if [[ $DRY -eq 1 ]]; then echo "[dry-run] $*"; else "$@"; fi; }

verifier(){
  [[ -d "$SRC" ]] || die "session introuvable : $SRC"
  local ok=1
  for f in "pdf/livret-formation-$low.pdf" "pdf/livret-site-$low.pdf" index.html apprenants.html formateur.html animation.html; do
    [[ -s "$SRC/$f" ]] && echo "ok   $f" || { echo "MANQUE $f"; ok=0; }
  done
  [[ $ok -eq 1 ]] || die "fichiers manquants"
  python3 - "$SRC" "$low" "$up" <<'PY'
import sys,re,glob,os
from pypdf import PdfReader
src,low,up=sys.argv[1:4];bad=[]
for k in ('formation','site'):
    p=f'{src}/pdf/livret-{k}-{low}.pdf';r=PdfReader(p);t='\n'.join(x.extract_text() or '' for x in r.pages)
    print(f'     livret-{k} : {len(r.pages)} pages, {os.path.getsize(p)/1e6:.1f} Mo')
    if up not in t: bad.append(f'{k} : code {up} absent du texte')
    for w in ('260053','Seyne','30 novembre'):
        if w in t: bad.append(f'{k} : reste « {w} »')
    if re.search(r'\d+ / \d+',t) is None: bad.append(f'{k} : pagination absente')
for f in glob.glob(src+'/*.html'):
    t=open(f,encoding='utf-8').read()
    for w in ('260053','Seyne','30 novembre'):
        if w in t: bad.append(f'{os.path.basename(f)} : reste « {w} »')
if bad: print('\n'.join(bad));sys.exit(1)
print('     contenu : aucun reste d\'une autre session')
PY
}

supports(){
  verifier
  [[ -d "$SUPPORTS_DIR/.git" ]] || die "dépôt supports introuvable"
  run mkdir -p "$SUPPORTS_DIR/pdf/$low"
  for k in formation site; do run cp "$SRC/pdf/livret-$k-$low.pdf" "$SUPPORTS_DIR/pdf/$low/livret-$k-$low.pdf"; done
  [[ $DRY -eq 1 ]] && { echo "[dry-run] mise à jour registre, index, README"; return; }
  python3 - "$SUPPORTS_DIR" "$low" "$up" "$BASE_SUP" "$BASE_ACA" "$TITRE" "$DATES" "$FIN" "$NOTE" <<'PY'
import sys,re,os,hashlib,datetime
from pypdf import PdfReader
root,low,up,bs,ba,titre,dates,fin,note=sys.argv[1:10]
ed=datetime.date.today().strftime('%d/%m/%Y')
# --- registre
rp=f'{root}/registre-supports.csv';raw=open(rp,encoding='utf-8-sig').read().splitlines();head=raw[0];rows=raw[1:]
old=[r for r in rows if r.split(';')[0]==up]
if old and not titre: titre=old[0].split(';')[1]
if old and not dates: dates=old[0].split(';')[2]
if not titre or not dates: sys.exit('--titre et --dates requis pour une nouvelle session')
rows=[r for r in rows if r.split(';')[0]!=up]
info={}
for k,lab in (('formation','Livret de formation apprenant'),('site','Livret du site')):
    p=f'{root}/pdf/{low}/livret-{k}-{low}.pdf';n=len(PdfReader(p).pages);sz=os.path.getsize(p)/1e6;sha=hashlib.sha256(open(p,'rb').read()).hexdigest()
    info[k]=(n,sz);rows.append(f'{up};{titre};{dates};{lab};{n};{sz:.1f};{sha};{bs}/pdf/{low}/livret-{k}-{low}.pdf;{ed}')
open(rp,'w',encoding='utf-8-sig',newline='\n').write('\n'.join([head]+rows)+'\n')
# --- index : carte
ip=f'{root}/index.html';t=open(ip,encoding='utf-8').read()
m=re.search(rf'<article class="card" data-fin="([^"]*)"><div class="top"><span class="code">{up}</span>.*?</article>',t,re.S)
if m and not fin: fin=m.group(1)
if not fin: sys.exit('--fin requis pour une nouvelle carte')
def pr(k,lab,fn):
    n,sz=info[k];h=f'pdf/{low}/livret-{k}-{low}.pdf'
    return f'<div class="pr"><a class="btn " href="{h}" target="_blank" rel="noopener">{lab}<small>PDF · {n} pages · {sz:.1f} Mo</small></a><a class="dl" href="{h}" download="{up}_{fn}.pdf" title="Télécharger">⬇</a></div>'
card=(f'<article class="card" data-fin="{fin}"><div class="top"><span class="code">{up}</span><span class="dates">{dates}</span></div><h3>{titre}</h3><div class="btns">'
 f'<a class="btn main" href="{ba}/sessions/{low}/apprenants.html?e=p" target="_blank" rel="noopener">Site apprenant<small>à ouvrir en ligne</small></a>'
 +pr('site','Livret du site','livret-du-site')+pr('formation','Livret de formation apprenant','livret-formation-apprenant')+'</div></article>')
if m: t=t[:m.start()]+card+t[m.end():]
else:
    g=t.index('id="g-venir"');e=t.index('</div><h2',g) if '</div><h2' in t[g:] else None
    arts=[(mm.start(),mm.group(1)) for mm in re.finditer(r'<article class="card" data-fin="([^"]*)"',t[g:e if e else len(t)])]
    pos=next((g+s for s,f in arts if f>fin),(e if e else len(t)))
    t=t[:pos]+card+t[pos:]
open(ip,'w',encoding='utf-8').write(t)
assert t.count('<article')==t.count('</article>')
# --- README
if note:
    rd=f'{root}/README.md';r=open(rd,encoding='utf-8').read().rstrip('\n')
    open(rd,'w',encoding='utf-8').write(r+f'\n\n{ed} : {note}\n')
print(f'supports : {up} mis à jour ({info["formation"][0]} p. formation, {info["site"][0]} p. site)')
PY
  # contrôle : empreinte copiée = source
  for k in formation site; do
    [[ "$(sha256sum "$SRC/pdf/livret-$k-$low.pdf" | cut -d' ' -f1)" == "$(sha256sum "$SUPPORTS_DIR/pdf/$low/livret-$k-$low.pdf" | cut -d' ' -f1)" ]] || die "empreinte différente : $k"
  done
  echo "     copie vérifiée (SHA-256 identiques)"
  git -C "$SUPPORTS_DIR" add -A
  if git -C "$SUPPORTS_DIR" diff --cached --quiet; then echo "     supports : rien à valider"; return; fi
  git -C "$SUPPORTS_DIR" commit -q -m "Supports $up : livrets formation et site, registre, index

${TRAILERS:-}"
  [[ $PUSH -eq 1 ]] && git -C "$SUPPORTS_DIR" push -q origin HEAD:main && echo "     supports : poussé sur main" || echo "     supports : commit local (ajouter --push)"
}

academy(){
  [[ -d "$ACADEMY_DIR/.git" ]] || die "dépôt academy introuvable : $ACADEMY_DIR"
  run git -C "$ACADEMY_DIR" add "sessions/$low"
  if [[ $DRY -eq 0 ]] && git -C "$ACADEMY_DIR" diff --cached --quiet; then echo "     academy : rien à valider"; return; fi
  run git -C "$ACADEMY_DIR" commit -q -m "Session $up : mise à jour de la plateforme

${TRAILERS:-}"
  [[ $PUSH -eq 1 ]] && run git -C "$ACADEMY_DIR" push -q origin HEAD:main && echo "     academy : poussé sur main" || echo "     academy : commit local (ajouter --push)"
}

case "$cmd" in
  verifier) verifier;; supports) supports;; academy) academy;; tout) verifier; academy; supports;;
  *) die "commande inconnue : $cmd";;
esac
