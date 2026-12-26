.PHONY: package rc1
package rc1:
	bash scripts/package-rc.sh

.PHONY: qa build build-release run clean
qa:
	bash scripts/qa.sh
build:
	swift build
build-release:
	swift build -c release
run:
	bash script/build_and_run.sh
clean:
	swift package clean
