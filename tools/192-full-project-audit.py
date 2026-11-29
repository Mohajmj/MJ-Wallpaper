from pathlib import Path
import re, json

ROOT=Path(".")
OUT=Path("/mnt/files/mj/نتيجة/192-FULL-PROJECT-AUDIT.txt")
lines=["MJ-Wallpaper 1.2.2 | FULL PROJECT AUDIT"]

def add(title, value):
    lines.extend(["", "===== "+title+" =====", str(value)])

def read(path):
    p=ROOT/path
    return p.read_text(encoding="utf-8",errors="replace") if p.is_file() else None

def inventory(path, suffixes=None):
    p=ROOT/path
    if not p.exists():
        return "MISSING DIRECTORY"
    result=[]
    for f in sorted(p.rglob("*")):
        if f.is_file() and (suffixes is None or f.suffix.lower() in suffixes):
            result.append(f"{f} | {f.stat().st_size} bytes")
    return "\n".join(result) if result else "EMPTY"

# Core project files
for name in [
    "project.yml","Info.plist",".gitignore","README-AR.md","README.md",
    "Docs/TEST-REPORT.md",".github/workflows/build-ipa.yml",
    "tools/build_ipa.sh"
]:
    data=read(name)
    add(name, data if data is not None else "MISSING")

# Project configuration facts
yml=read("project.yml") or ""
plist=read("Info.plist")
facts=[]
for label,pattern in [
    ("deployment target",r"IPHONEOS_DEPLOYMENT_TARGET\s*:\s*[\"']?([0-9.]+)"),
    ("bundle identifier",r"PRODUCT_BUNDLE_IDENTIFIER\s*:\s*[\"']?([^\s\"']+)"),
    ("marketing version",r"MARKETING_VERSION\s*:\s*[\"']?([^\s\"']+)"),
    ("build number",r"CURRENT_PROJECT_VERSION\s*:\s*[\"']?([^\s\"']+)"),
    ("Info plist generation",r"GENERATE_INFOPLIST_FILE\s*:\s*[\"']?([^\s\"']+)")
]:
    m=re.search(pattern,yml)
    facts.append(label+": "+(m.group(1) if m else "NOT FOUND"))
facts.append("Info.plist exists: "+str(plist is not None))
if plist:
    try:
        import plistlib
        obj=plistlib.loads(plist.encode())
        for k in ["CFBundleIdentifier","CFBundleShortVersionString","CFBundleVersion","MinimumOSVersion","NSPhotoLibraryUsageDescription","NSPhotoLibraryAddUsageDescription","NSDocumentsFolderUsageDescription"]:
            facts.append(k+": "+str(obj.get(k,"NOT SET")))
    except Exception as e:
        facts.append("Info.plist parse error: "+str(e))
add("CONFIGURATION SUMMARY","\n".join(facts))

# Workflow and tools
add("WORKFLOW FILES",inventory(".github",None))
add("TOOLS INVENTORY",inventory("tools",{".sh",".py"}))
add("TEST FILES",inventory("Tests",None))
add("DOCS INVENTORY",inventory("Docs",None))

# Resource inventory and backup-like files
add("RESOURCES INVENTORY",inventory("Resources",None))
backup_files=[]
for folder in ["Sources","Resources","Docs"]:
    p=ROOT/folder
    if p.exists():
        for f in p.rglob("*"):
            if f.is_file() and (".pre-" in f.name or ".backup" in f.name.lower() or f.name.endswith("~")):
                backup_files.append(str(f))
add("BACKUP-LIKE FILES INSIDE SOURCE RESOURCES DOCS","\n".join(backup_files) or "NONE")

# Swift source structure and risk markers
swift_files=sorted((ROOT/"Sources").rglob("*.swift")) if (ROOT/"Sources").exists() else []
add("SWIFT SOURCE FILES", "\n".join(f"{p} | {p.stat().st_size} bytes" for p in swift_files) or "NONE")
markers=[]
for p in swift_files:
    s=p.read_text(encoding="utf-8",errors="replace")
    for i,line in enumerate(s.splitlines(),1):
        if re.search(r"TODO|FIXME|fatalError\(|try!| as! ",line):
            markers.append(f"{p}:{i}: {line.strip()}")
add("SWIFT RISK MARKERS","\n".join(markers) or "NONE FOUND")

# Localization keys
locs=sorted((ROOT/"Resources").rglob("Localizable.strings")) if (ROOT/"Resources").exists() else []
for p in locs:
    content=p.read_text(encoding="utf-8",errors="replace")
    keys=re.findall(r'^\s*"([^"]+)"\s*=',content,re.M)
    add("LOCALIZATION "+str(p),"\n".join(keys))

# Git metadata and ignore status
git=ROOT/".git"
git_info=[".git directory exists: "+str(git.exists())]
if git.exists():
    import subprocess
    for args,label in [
        (["git","status","--short"],"git status"),
        (["git","branch","--show-current"],"current branch"),
        (["git","remote","-v"],"remotes"),
        (["git","log","-1","--oneline"],"last commit")

    ]:

        try:

            r=subprocess.run(args,capture_output=True,text=True,timeout=10)

            git_info.append(label+":\n"+(r.stdout.strip() or r.stderr.strip() or "EMPTY"))

        except Exception as e:

            git_info.append(label+": ERROR "+str(e))

else:

    git_info.append("Git metadata unavailable in this workspace")

add("GIT STATE","\n".join(git_info))

# Root inventory and build output presence

add("ROOT INVENTORY",inventory(".",None))

add("BUILD OUTPUT STATUS","\n".join(

    f"{x}: {(ROOT/x).exists()}" for x in ["build","Payload","MJ-Wallpaper.ipa"]

))

OUT.parent.mkdir(parents=True,exist_ok=True)

OUT.write_text("\n".join(lines),encoding="utf-8")

print("REPORT CREATED")

