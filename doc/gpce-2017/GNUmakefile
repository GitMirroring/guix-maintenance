SKRIBILO := skribilo
PDFLATEX := pdflatex
RUBBER   := rubber

.DEFAULT_GOAL := gpce.pdf

%.pdf: %.tex
	$(RUBBER) --pdf -I $$PWD "$<"

%.tex: %.skb
	$(SKRIBILO)  -t latex -o "$@" "$<"
