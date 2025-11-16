all: page.html

web_generator: web_generator.c
	gcc -o web_generator web_generator.c

page.html: web_generator
	./web_generator > page.html

clean:
	rm -f web_generator page.html
