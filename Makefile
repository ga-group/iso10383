SHELL := /bin/zsh

include .make.env

all: .imported.MarketsIndividuals .imported.BusinessCentersIndividuals
canon: MarketsIndividuals.ttl.canon BusinessCentersIndividuals.ttl.canon
check: check.MarketsIndividuals check.BusinessCentersIndividuals

TODAY := $(shell dateconv today)


download: download/ISO10383_MIC_$(TODAY).xlsx

download/ISO10383_MIC_$(TODAY).xlsx:
	curl -L -o $@ 'https://www.iso20022.org/sites/default/files/ISO10383_MIC/ISO10383_MIC.xlsx'
	if diff -q $@ download/ISO10383_MIC_latest.xlsx; then \
		$(RM) $@; \
	else; \
		ln -f $@ download/ISO10383_MIC_latest.xlsx; \
	fi

%.ttl.canon: %.ttl
	rapper -i turtle $< >/dev/null
	ttl2ttl --sortable $< \
	| tr '@' '\001' \
	| sort -u \
	| tr '\001' '@' \
	| ttl2ttl -B \
	> $@ && mv $@ $<

xheck.MarketsIndividuals: ADDITIONAL = BusinessCentersIndividuals.ttl onto/fibo-fnd-plc-loc.ttl

xheck.%: %.ttl shacl/%.shacl.ttl
	truncate -s 0 /tmp/$@.ttl
	$(stardog) data add --remove-all -g "http://data.ga-group.nl/iso10383/" iso $< $(ADDITIONAL)
	$(stardog) icv report --output-format PRETTY_TURTLE -g "http://data.ga-group.nl/iso10383/" -r -l -1 iso shacl/$*.shacl.ttl \
        >> /tmp/$@.ttl || true
	$(MAKE) $*.rpt

xheck.%: %.ttl shacl/%.shacl.sql
	$(RM) tmp/shacl-*.qry
	mawk 'BEGIN{f=0}/\f/{f++;next}{print>"tmp/shacl-"f".qry"}' $(filter %.sql, $^)
	truncate -s 0 /tmp/$@.ttl
	$(stardog) data add --remove-all -g "http://data.ga-group.nl/iso10383/" iso $< $(ADDITIONAL)
	for i in tmp/shacl-*.qry; do \
		$(stardog) query execute --format PRETTY_TURTLE -g "http://data.ga-group.nl/iso10383/" -r -l -1 iso $${i}; \
	done \
        >> /tmp/$@.ttl || true
	$(MAKE) $*.rpt

%.rpt: /tmp/check.%.ttl
	$(sparql) --results text --data $< --query sql/valrpt.sql

.PRECIOUS: .checked.%
.checked.%: .imported.% shacl/%.shacl.ttl shacl/%.shacl.sql
	shacl2sparql.py -o urn:tmp:$*.report shacl/$*.shacl.ttl $(ADDITIONAL) \
	| $(csvsql) IGNORE_PARAMS=ON -u GRAPH="http://data.ga-group.nl/iso10383/$*/"
	m4 shacl/$*.shacl.sql \
	| $(csvsql) -u GRAPH="http://data.ga-group.nl/iso10383/$*/" -u REPORTGRAPH="urn:tmp:$*.report"
	touch $@

chsum.%: /home/freundt/devel/shacl2sparql/sql/virtrpt.sql .checked.%
	grep -iF prefix shacl/$*.shacl.ttl \
	> tmp/$@
	$(csvsql) $< -u REPORTGRAPH="urn:tmp:$*.report" \
	| unqpc --only-printable \
	>> tmp/$@
	/home/freundt/devel/shacl2sparql/scripts/prefix-massage.awk -F'\t' tmp/$@ \
	| mawk '$$0="| "$$0"\t"' \
	| column -t -s $$'\t' -o ' | '

.PRECIOUS: .banged.%
.banged.%: /home/freundt/devel/shacl2sparql/sql/bangrpt.sql .checked.%
	$(csvsql) $< -u GRAPH="http://data.ga-group.nl/iso10383/$*/" -u REPORTGRAPH="urn:tmp:$*.report"
	touch $@

check.%: chsum.% .banged.%
	:


.imported.%:: %.ttl.repl sql/repl-%.sql
	rapper -c -i turtle $<
	$(csvsql) < sql/repl-$*.sql \
	&& touch $@ && $(RM) -- $<

.imported.%:: %.ttl sql/load-%.sql
	rapper -c -i turtle $<
	$(csvsql) < sql/load-$*.sql \
	&& touch $@

export.%: sql/dump-%.sql .imported.%
	m4 $< | $(csvsql)
	$(RM) $@
	$(RSYNC)/tmp/$*.ttl /tmp/$*.ttl
	-mawk '(x+=$$0=="")<=3&&($$0==""||(x=0)||1)' $*.ttl > $@
	sed 's/rdf:type/a/' /tmp/$*.ttl \
	| ttl2ttl --sortable --expand-generic \
	| sort -u \
	| ttl2ttl -BQU \
	| sed '/^@/d;s@rdf:predicate\ta@rdf:predicate\trdf:type@' \
	>> $@
	mv $@ $*.ttl
	touch .imported.$*

daily: .daily
.daily: download/ISO10383_MIC_latest.xlsx
	scripts/rdISO10383.R $< \
	| tarql -t --stdin sql/ISO10383.tarql \
	| sed 's@ModifiedMICStatus@ActiveMICStatus@' \
	>> MarketsIndividuals.ttl.repl
	touch $@

irreg: .irreg
.irreg: download/business-center-latest.xml
	xsltproc scripts/rdfpml.xsl $< \
	| tarql -t --stdin sql/FpML.tarql \
	| grep -vF 'lcc-3166-1:' \
	| sed 's@rdf:type@a@; s@  *@ @g' \
	>> BusinessCentersIndividuals.ttl.repl
	touch $@

setup-stardog:
	$(stardog)-admin db create -o reasoning.sameas=OFF -n iso
	$(stardog) namespace add --prefix fibo-fbc-fct-mkt --uri https://spec.edmcouncil.org/fibo/ontology/FBC/FunctionalEntities/Markets/ iso
	$(stardog) namespace add --prefix fibo-fbc-fct-mkti --uri https://spec.edmcouncil.org/fibo/ontology/FBC/FunctionalEntities/MarketsIndividuals/ iso
	$(stardog) namespace add --prefix fibo-fbc-fct-bc --uri https://spec.edmcouncil.org/fibo/ontology/FBC/FunctionalEntities/BusinessCenters/ iso
	$(stardog) namespace add --prefix fibo-fbc-fct-bci --uri https://spec.edmcouncil.org/fibo/ontology/FBC/FunctionalEntities/BusinessCentersIndividuals/ iso

unsetup-stardog:
	$(stardog)-admin db drop iso
