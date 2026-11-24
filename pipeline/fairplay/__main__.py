"""python -m fairplay {extract,cohort,sources} ...   (see pipeline/README.md)"""
import sys


def main():
    cmds = {"extract": "fairplay.extract", "cohort": "fairplay.cohort", "sources": "fairplay.sources"}
    if len(sys.argv) < 2 or sys.argv[1] not in cmds:
        sys.exit("usage: python -m fairplay {extract,cohort,sources} [options]   (-h for help on each)")
    import importlib
    mod = importlib.import_module(cmds[sys.argv[1]])
    mod.main(sys.argv[2:])


if __name__ == "__main__":
    main()
