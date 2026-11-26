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
	open ./build/Landlord.app

install: app
	pkill -x Landlord 2>/dev/null || true
	rm -rf /Applications/Landlord.app
	cp -R ./build/Landlord.app /Applications/Landlord.app
	open /Applications/Landlord.app

audit: app
	./scripts/compliance-check.sh

clean:
	rm -rf .build build
