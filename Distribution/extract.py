import pathlib, shutil, sys, zipfile

model = sys.argv[1]
with zipfile.ZipFile(model + ".zip.tmp") as archive:
    for line in pathlib.Path("Distribution/SHA256SUMS.txt").read_text().splitlines():
        name = line.split("  ", 1)[1]
        prefix = "Models/Image/" + model + "/"
        if not name.startswith(prefix):
            continue
        suffix = name[len(prefix):]
        matches = [p for p in archive.namelist() if p == suffix or p.endswith("/" + suffix)]
        if len(matches) != 1:
            raise ValueError((suffix, matches))
        path = pathlib.Path(name)
        path.parent.mkdir(parents=True, exist_ok=True)
        with archive.open(matches[0]) as src, path.open("wb") as dst:
            shutil.copyfileobj(src, dst)
