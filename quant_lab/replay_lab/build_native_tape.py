"""Explicit Linux lab build. No runtime compilation/search/loading by the app."""
import argparse
from pathlib import Path
import subprocess
import sysconfig

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("destination",type=Path)
    args=p.parse_args()
    args.destination.mkdir(mode=0o700,parents=True,exist_ok=True)
    target=args.destination.resolve()/("_tradelab_replay_tape"+sysconfig.get_config_var("EXT_SUFFIX"))
    source=Path(__file__).resolve().with_name("native_tape.c")
    subprocess.run(["cc","-O3","-std=c11","-Wall","-Wextra","-Werror","-fPIC","-shared",
                    "-I",sysconfig.get_path("include"),str(source),"-o",str(target)],check=True)
    print(target.name)

if __name__=="__main__":
    main()
