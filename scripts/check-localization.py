#!/usr/bin/env python3
"""Lists UI strings in Sources/Hoardless that have no French translation in Resources/fr.lproj.

Run from anywhere: python3 scripts/check-localization.py
It finds string literals passed to SwiftUI views that localize (Text, Button, Label, ...),
String(localized:), LocalizedStringKey(...), and the static titles in a few files, turns
interpolations into %@ / %lld like SwiftUI does, and compares them with the .strings keys.
Prints a GitHub Actions warning per missing string. Exits 0 either way."""
import re, glob, os
# Find Swift string literals (single-line, with interpolation support) and their preceding context.
def literals(src):
    i=0; n=len(src)
    while i<n:
        c=src[i]
        if src.startswith('//',i):
            j=src.find('\n',i); i = n if j<0 else j; continue
        if src.startswith('"""',i):
            j=src.find('"""',i+3); i=j+3; continue
        if c=='"':
            j=i+1; depth=0; buf=''
            while j<n:
                if src[j]=='\\' and j+1<n and src[j+1]=='(':
                    # interpolation: find matching paren
                    k=j+2; d=1
                    while d>0:
                        if src[k]=='(': d+=1
                        elif src[k]==')': d-=1
                        elif src[k]=='"':
                            # nested string inside interpolation
                            k2=k+1
                            while src[k2]!='"':
                                if src[k2]=='\\': k2+=1
                                k2+=1
                            k=k2
                        k+=1
                    buf+=src[j:k]; j=k; continue
                if src[j]=='\\': buf+=src[j:j+2]; j+=2; continue
                if src[j]=='"': break
                buf+=src[j]; j+=1
            yield i, buf
            i=j+1; continue
        i+=1
out=[]
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
for f in sorted(glob.glob(os.path.join(ROOT, "Sources", "Hoardless", "*.swift"))):
    src=open(f).read()
    for pos,lit in literals(src):
        line=src.count('\n',0,pos)+1
        ctx=src[max(0,pos-40):pos].replace('\n',' ')
        out.append((f.split('/')[-1],line,ctx,lit))
ALL = out



auto=re.compile(r"(\bText|TextField|Button|Label|Toggle|Section|Picker|Stepper|navigationTitle|help|confirmationDialog|LabeledContent|TableColumn|Menu|LocalizedStringKey|String\(localized:|EmptyState\(section: \.\w+, title:|\bmessage:|Text\(cond)\s*\(?\s*$")
static_ctx=re.compile(r'(case \w+ = |return |title: |detail: |group: |label: |var group: String = )\s*$')
def interps(lit):
    out=[];i=0
    while True:
        j=lit.find('\\(',i)
        if j<0: break
        k=j+2;dep=1
        while dep:
            if lit[k]=='(': dep+=1
            elif lit[k]==')': dep-=1
            k+=1
        out.append((j,k,lit[j+2:k-1])); i=k
    return out
INT=re.compile(r'(\.count$|^n$|^keptBack$|^skippedGroups$|^months$|^m / 12$|^getuid\(\)$|^picked$|selectedCount$|^lowSpaceGB$|^Int\()')
STR=re.compile(r'(\?\? ""|formatted\(|formatBytes\(|\.name$|\.title$|\.message$|\.path$|\.version$|currentVersion|^device$|\.folder$|localizedDescription|^\$0$|^what$|\.label$|lastPathComponent|rawValue|Image\(systemName|^failure\.message$|scope)')
keys={};unknown=[]
for f,l,ctx,lit in ALL:
    c=ctx.rstrip()
    is_auto=bool(auto.search(ctx))
    is_static=bool(static_ctx.search(ctx)) and f in ('ContentView.swift','Theme.swift','JunkCleaner.swift','SimilarPhotos.swift','LoginItems.swift')
    if not (is_auto or is_static): continue
    if not re.search(r'[A-Za-z]{2,}',lit): continue
    if f=='JunkCleaner.swift' and is_static and not is_auto and re.match(r'^[a-z0-9-]+$',lit): continue
    parts=interps(lit)
    key=lit; spec_ok=True
    if parts:
        # literal % is escaped as %% when the string has interpolations
        rebuilt='';prev=0
        for j,k,expr in parts:
            rebuilt+=lit[prev:j].replace('%','%%')+lit[j:k]; prev=k
        rebuilt+=lit[prev:].replace('%','%%')
        key=lit=rebuilt
        parts=interps(lit)
    for j,k,expr in reversed(parts):
        if INT.search(expr): sp='%lld'
        elif STR.search(expr): sp='%@'
        else: unknown.append((f,l,expr,lit)); sp='%@'
        key=key[:j]+sp+key[k:]
    key=key.replace('\\"','"')
    keys.setdefault(key,[]).append(f"{f}:{l}")

def read_strings(path):
    keys = set()
    for line in open(path, encoding="utf-8"):
        m = re.match(r'^"((?:[^"\\]|\\.)*)"\s*=', line)
        if m:
            keys.add(m.group(1).replace('\\"', '"').replace("\\\\", "\\"))
    return keys

fr = read_strings(os.path.join(ROOT, "Resources", "fr.lproj", "Localizable.strings"))
missing = [key for key in keys if key not in fr and not re.fullmatch(r"[a-z0-9.]+", key)]
for key in missing:
    where = keys[key][0]
    print(f"::warning file=Sources/Hoardless/{where.split(':')[0]},line={where.split(':')[1]}::No French translation for \"{key}\"")
print(f"{len(keys)} strings, {len(missing)} without a French translation.")
