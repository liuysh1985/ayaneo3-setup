# This plugin's backend is pure Python (main.py), so there is no native binary
# to cross-compile. The Decky CLI still runs backend/Dockerfile -> entrypoint.sh
# -> make, and expects any binaries to land in backend/out. An empty out/ is fine.
.PHONY: all
all:
	mkdir -p ./out

.PHONY: clean
clean:
	rm -rf ./out
