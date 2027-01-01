#!/usr/bin/env python3
"""Writes the English texts of the app: Localization/en.json -> Resources/en.lproj/Localizable.strings.
Says which German texts have no English one yet. See docs/sprache.md.
Usage: tools/localize.py            after texts changed
       tools/localize.py --check    only look, exit 1 when something is missing"""
import glob, json, os, re, subprocess, sys

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.chdir(root)
work = os.path.expanduser("~/Library/Developer/FinanzVault/localize")

def literals(src):
    # Every string literal of a Swift file, also those inside of others.
    out=[]; n=len(src)
    def code(i,stop,depth,par):
        d=0
        while i<n:
            c=src[i]
            if src.startswith('//',i): i=src.find('\n',i); i=n if i<0 else i; continue
            if src.startswith('/*',i): i=src.find('*/',i)+2; continue
            if c=='#' or c=='"':
                m=re.compile(r'(#*)("""|")').match(src,i)
                if m: i=string(i,len(m[1]),m[2]=='"""',depth,par); continue
                m=re.compile(r'#+/').match(src,i)
                if m: e=src.find('/'+m[0][:-1],i+len(m[0])); i=e+len(m[0]); continue
            if c=='/' and re.match(r'/(?![\s/*=])[^\n]*?(?<!\\)/',src[i:i+400]) and re.search(r'(\(|,|:|=|of:|in:|with:|\[|\|\||&&|!|return|with)\s*$',src[max(0,i-12):i]):
                j=i+1; cls=False
                while src[j]!='\n':
                    if src[j]=='\\': j+=2; continue
                    if src[j]=='[': cls=True
                    if src[j]==']': cls=False
                    if src[j]=='/' and not cls: break
                    j+=1
                i=j+1; continue
            if c=='(' : d+=1
            if c==')':
                if stop and d==0: return i
                d-=1
            i+=1
        return i
    def string(s,h,multi,depth,par):
        q='"""' if multi else '"'; i=s+h+len(q); esc='\\'+'#'*h; end=q+'#'*h; parts=[]; buf=''; me=len(out); out.append(None)
        while i<n:
            if src.startswith(end,i): i+=len(end); break
            if src.startswith(esc+'(',i):
                j=code(i+len(esc)+1,True,depth+1,me); parts.append(buf); buf=''; parts.append(('i',src[i+len(esc)+1:j])); i=j+1; continue
            if src.startswith(esc,i): buf+=src[i:i+len(esc)+1]; i+=len(esc)+1; continue
            buf+=src[i]; i+=1
        parts.append(buf); out[me]=dict(s=s,e=i,h=h,multi=multi,parts=parts,depth=depth,par=par); return i
    code(0,False,0,None); return out

def plain(key): return re.sub(r"%(?:\d+\$)?(?:lld|@|lf|d|f|llu|u|ld)", "%@", key)

# The compiler knows the texts SwiftUI looks up by itself.
os.makedirs(work + "/found", exist_ok=True)
made = subprocess.run(["swift", "build", "-c", "debug", "--scratch-path", work + "/build", "-Xswiftc", "-emit-localized-strings", "-Xswiftc", "-emit-localized-strings-path", "-Xswiftc", work + "/found"], capture_output=True, text=True)
if made.returncode: sys.exit("\n".join(l for l in made.stdout.splitlines() if "error" in l) or "build failed")
tests = re.compile(r"SelfTest|Snapshot\.swift|SeedData|Practice|SampleStatement|SpeedTest")
keys = {}
for path in glob.glob(work + "/found/*.stringsdata"):
    data = json.load(open(path))
    if tests.search(data["source"]) or not os.path.exists(data["source"]): continue
    for one in data["tables"].get("Localizable", []): keys.setdefault(one["key"], data["source"])
# The others stand in loc("…").
for path in glob.glob("Sources/**/*.swift", recursive=True):
    if tests.search(path): continue
    text = open(path).read()
    # The end of this file is for tests.
    if path.endswith("/Phone.swift"): text = text[:text.index("enum PhoneTest")]
    for one in literals(text):
        if not re.search(r"\bloc\((?:key: )?$", text[max(0, one["s"] - 12):one["s"]]): continue
        holes = len(one["parts"]) > 1
        key = "".join((p.replace("%", "%%") if holes else p) if isinstance(p, str) else "%@" for p in one["parts"])
        keys.setdefault(key.replace("\\n", "\n").replace('\\"', '"'), path)

english = json.load(open("Localization/en.json"))
same = set(json.load(open("Localization/same.json")))
out, missing, used = {}, [], set()
for key, path in sorted(keys.items()):
    german = plain(key)
    if "%%" in german and german not in english: german = german.replace("%%", "%")
    if german in english:
        used.add(german)
        value = english[german]
        signs = re.findall(r"%(?:\d+\$)?(?:lld|@|lf|d|f|llu|u|ld)", key)
        if signs:
            value = re.sub(r"%(?![@%])", "%%", value)
            for sign in signs: value = value.replace("%@", "\0" + sign[1:], 1)
            value = value.replace("\0", "%")
        out[key] = value
    elif german not in same and re.search(r"[A-Za-zÄÖÜäöüß]{2,}", german.replace("%@", "")): missing.append((os.path.basename(path), german))
# Texts behind loc(key:) are values of an enum.
for german, value in english.items():
    if "%" not in german: out.setdefault(german, value)
for path, german in missing: print(f"no English text: {path}: {german}")
if "--check" in sys.argv: sys.exit(1 if missing else 0)
quote = lambda t: json.dumps(t, ensure_ascii=False)
os.makedirs("Resources/en.lproj", exist_ok=True)
with open("Resources/en.lproj/Localizable.strings", "w") as file:
    file.write("/* Made by tools/localize.py from Localization/en.json. */\n" + "".join(f"{quote(k)} = {quote(v)};\n" for k, v in sorted(out.items())))
print(f"{len(out)} texts, {len(missing)} missing")
