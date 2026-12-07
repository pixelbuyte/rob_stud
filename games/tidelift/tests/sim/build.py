#!/usr/bin/env python3
# Builds harness.luau: mocks + every shared/server module wrapped as a loader function + the tests.
import pathlib, re, sys

HERE = pathlib.Path(__file__).resolve().parent
SRC = pathlib.Path(sys.argv[1]).resolve()
out = [HERE.joinpath("mocks.luau").read_text()]

def wrap(folder, path):
    name = path.name
    for suffix in (".server.luau", ".client.luau", ".luau"):
        if name.endswith(suffix):
            name = name[: -len(suffix)]
            break
    body = path.read_text()
    body = re.sub(r"^export type ", "type ", body, flags=re.M)
    return name, f'MODULE_DEFS["{folder}/{name}"] = function(script)\n{body}\nend\n'

for folder, sub in (("shared", "shared"), ("server", "server")):
    names = []
    for path in sorted(SRC.joinpath(sub).glob("*.luau")):
        name, code = wrap(folder, path)
        names.append(name)
        out.append(code)
    out.append(f'FOLDERS["{folder}"] = makeFolder("{folder}", {{ {", ".join(repr(n).replace(chr(39), chr(34)) for n in names)} }})\n')

out.append('FOLDERS["shared"].Name = "TideliftShared"\nFOLDERS["shared"].Parent = SERVICES.ReplicatedStorage\n')
out.append(HERE.joinpath("tests.luau").read_text())
HERE.joinpath("harness.luau").write_text("\n".join(out))
print("wrote", HERE.joinpath("harness.luau"))
