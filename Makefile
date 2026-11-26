.PHONY: test build app release run install audit clean

test:
	swift test

build:
	swift build -c release

app:
	./scripts/build-app.sh

release:
	./scripts/build-app.sh --universal --package

run: app
	open ./build/PortScope.app

install: app
	pkill -x PortScope 2>/dev/null || true
	rm -rf /Applications/PortScope.app
	cp -R ./build/PortScope.app /Applications/PortScope.app
	open /Applications/PortScope.app

audit: app
	./scripts/compliance-check.sh

clean:
	rm -rf .build build
