#!/usr/bin/env python3
"""Syntax-balance gate: per-file brace/paren/bracket balance with strings &
comments stripped, depth never negative, ends at 0; flags code lines where a
trailing // comment swallows a lone '{' (the v0.7.0 CommandRouter bug)."""
import pathlib, re, sys
root = pathlib.Path(__file__).resolve().parent.parent
files = sorted((root/'Sources').rglob('*.swift'))
problems = []
def strip(src):
    out=[]; i=0; n=len(src)
    while i<n:
        if src.startswith('//',i):
            j=src.find('\n',i); i=n if j<0 else j; continue
        if src.startswith('/*',i):
            d=1; i+=2
            while i<n and d:
                if src.startswith('/*',i): d+=1; i+=2
                elif src.startswith('*/',i): d-=1; i+=2
                else: i+=1
            continue
        if src[i]=='#' and i+1<n and src[i+1]=='"':
            hashes=1
            while i+hashes<n and src[i+hashes]=='#': hashes+=1
            if i+hashes<n and src[i+hashes]=='"':
                end='"'+'#'*hashes; j=src.find(end,i+hashes+1)
                seg=src[i:j if j>=0 else n]; out.append('\n'*seg.count('\n'))
                i=(j+len(end)) if j>=0 else n; continue
        if src.startswith('"""',i):
            j=src.find('"""',i+3); seg=src[i:j if j>=0 else n]
            out.append('\n'*seg.count('\n')); i=(j+3) if j>=0 else n; continue
        if src[i]=='"':
            i+=1
            while i<n:
                if src[i]=='\\' and i+1<n and src[i+1]=='(':
                    # interpolation: keep inner code, balance its parens
                    d=1; i+=2; out.append('(')
                    while i<n and d:
                        if src[i]=='(': d+=1
                        elif src[i]==')': d-=1
                        out.append(src[i]); i+=1
                    continue
                if src[i]=='\\': i+=2; continue
                if src[i]=='"': i+=1; break
                if src[i]=='\n': break
                i+=1
            out.append('""'); continue
        out.append(src[i]); i+=1
    return ''.join(out)
for f in files:
    src=f.read_text()
    for ln,line in enumerate(src.splitlines(),1):
        m=re.search(r'\S\s*//[^"]*\{\s*$', line)
        if m and 'contains' not in line.split('//')[0][-0:]:
            # code before comment, brace only inside comment at EOL
            code=line.split('//')[0]
            if '{' not in code and re.search(r'\b(if|guard|else|func|while|for)\b', code) or code.rstrip().endswith((')', 'else')):
                problems.append(f"{f.relative_to(root)}:{ln}: trailing comment may swallow '{{': {line.strip()}")
    clean=strip(src)
    for open_c,close_c in [('{','}'),('(',')'),('[',']')]:
        depth=0; line_no=1; bad=False
        for ch in clean:
            if ch=='\n': line_no+=1
            elif ch==open_c: depth+=1
            elif ch==close_c:
                depth-=1
                if depth<0:
                    problems.append(f"{f.relative_to(root)}:{line_no}: extra '{close_c}'"); bad=True; break
        if not bad and depth!=0:
            problems.append(f"{f.relative_to(root)}: unbalanced {open_c}{close_c} depth={depth}")
    # malformed if/guard: condition line(s) ending without { and next non-empty not starting with ||/&&/. or {
    lines=clean.splitlines()
    for i,l in enumerate(lines):
        s=l.strip()
        if re.match(r'(if|guard|while)\b', s) and not s.endswith(('{','||','&&',',','(','.','?','=')) and '{' not in s:
            nxt=''
            for k in range(i+1,min(i+4,len(lines))):
                if lines[k].strip(): nxt=lines[k].strip(); break
            if nxt and not nxt.startswith(('||','&&','.','{','else')) and not s.endswith(('where',':')):
                # multi-line conditions are common; only flag if next looks like a statement
                if re.match(r'(return|say\(|state\.|let |var |print)', nxt):
                    problems.append(f"{f.relative_to(root)}:{i+1}: possible malformed if/guard: {s}")
if problems:
    print('\n'.join(problems)); sys.exit(1)
print(f"syntax-balance OK: {len(files)} Swift files")
