SLIDES=\
  title \
  rekado \
  title2 \
  reproducibility \
  reproducibility2 \
  reproducibility3 \
  reproducible-4 \
  reproducible-2 \
  reproducible-3 \
  big-graph-fixed \
  opaque-pip opaque-pip1 opaque-pip2 opaque-pip3 \
  conda1 conda2 \
  containers \
  containers-details \
  smoothie \
  dockerfile \
  giraffe \
  functional-thesis \
  functional1a functional1b functional1c \
  guix-features \
  31-guix2 31-guix3 31-guix4 31-guix5 \
  big-graph-reminder \
  transformations \
  env \
  manifest \
  cluster cluster2 cluster3 \
  time-travel describe \
  channels \
  docker-pack \
  nature \
  summary \
  end


# Extra slides for which there is no time:

BONUS= bonus \
  guix-architecture \
  profile-0 profile-1 rollback profile-1 \
  gc-1 gc-2 gc-3

GS = gs

slides.pdf: $(addsuffix .pdf, ${SLIDES} ${BONUS})
	${GS} -dBATCH -dNOPAUSE -q -sDEVICE=pdfwrite -sOutputFile=$@ $(addsuffix .pdf, ${SLIDES}) $(addsuffix .pdf, ${BONUS})

#%.pdf: %.svg
#	rsvg-convert -f pdf $< > $@

%.pdf: %.svg
	inkscape -z --export-dpi=300 --export-pdf=$@ $<

%.png: %.svg
	inkscape -z --export-height=800 --export-png=$@ $<
