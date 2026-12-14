elm.js: src/*.elm elm.json
	elm make src/Main.elm --optimize --output=elm.js

serve: elm.js
	python3 -m http.server 8000

.PHONY: serve
