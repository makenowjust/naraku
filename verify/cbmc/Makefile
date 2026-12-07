# Proofs of the scheme API with CBMC. Each harness in proofs/ runs once for
# each scheme.
#
#   make                      run all the proofs
#   make SCHEMES="UTF_8"      run the proofs of some schemes
#   make HARNESSES="next"     run some harnesses
#   make summary              print the results of the last runs
#   make cover                check that every assertion is reached
#   make cover-summary        print the results of the last checks
#   make check                both
#   make clean

CBMC ?= cbmc
export CBMC

ROOT := ../..
OUT := $(ROOT)/build/cbmc

SCHEMES ?= \
  UTF_8 SHIFT_JIS \
  SINGLE_BYTE US_ASCII WTF_8 CESU_8 \
  UTF_16LE UTF_16BE WTF_16LE WTF_16BE UTF_32LE UTF_32BE \
  EUC_JP EUC_KR EUC_TW BIG5 BIG5_HKSCS BIG5_UAO GBK CP949 GB18030 EMACS_MULE

HARNESSES ?= \
  scheme_info next next_contract next_inline length_inline invalid_span encode \
  scan count offset_of char_head char_head_inline char_head_local char_head_cached \
  word_paths

# char_head_local holds only for the schemes whose head is decided near the
# position.
SCHEMES_char_head_local := UTF_8 WTF_8 CESU_8 EMACS_MULE UTF_16LE UTF_16BE WTF_16LE WTF_16BE UTF_32LE UTF_32BE
# The word-at-a-time path is the same for all schemes.
SCHEMES_word_paths := UTF_8
BOUND_word_paths_UTF_8 := 24
schemes_of = $(if $(SCHEMES_$(1)),$(filter $(SCHEMES_$(1)),$(SCHEMES)),$(SCHEMES))

# The maximum length of the bytes for the harnesses that run over the whole
# bytes: more than two characters of the maximum length and more than the 8
# bytes of the word-at-a-time path, so that every path is reached.
BOUND_DEFAULT := 9
BOUND_CESU_8 := 13
# With the contract of nk_scheme_next, 9 bytes reach a step of 6 bytes of
# CESU-8 and the steps after it; 13 bytes take up to 18 minutes.
BOUND_scan_CESU_8 := 9
BOUND_count_CESU_8 := 9
BOUND_offset_of_CESU_8 := 9

BOUNDED_HARNESSES := scan count offset_of char_head char_head_inline char_head_cached word_paths

bound = $(or $(BOUND_$(1)),$(BOUND_DEFAULT))
harness_bound = $(or $(BOUND_$(1)_$(2)),$(call bound,$(2)))
# The bound of a harness for a scheme (`any` for a harness that takes any length).
bound_of = $(if $(filter $(1),$(BOUNDED_HARNESSES)),$(call harness_bound,$(1),$(2)),any)
# The loops run at most once for each byte (plus the exit).
unwind = $(shell echo $$(( $(call harness_bound,$(1),$(2)) + 2 )))

# Not used: --conversion-check reports the intended truncations to uint8_t of
# the encoders, and --enum-range-check the combinations of nk_scheme_flag_t,
# both defined in C.
CHECKS := \
  --bounds-check --pointer-check --pointer-primitive-check \
  --pointer-overflow-check --signed-overflow-check --unsigned-overflow-check \
  --undefined-shift-check --div-by-zero-check

# The harnesses of the whole bytes make more than the default 256 objects.
OPTIONS := --object-bits 12

DEPS := $(wildcard $(ROOT)/include/*.h $(ROOT)/include/naraku/*.h $(ROOT)/include/naraku/internal/*.h) $(wildcard $(ROOT)/src/encoding/scheme/*) sources/scheme.c sources/utf_8_trans_rows.c include/proof_common.h run_proof.sh intended_wraps.txt

PROOFS := $(foreach h,$(HARNESSES),$(foreach s,$(call schemes_of,$(h)),$(OUT)/$(h)-$(s).ok))
COVERS := $(PROOFS:.ok=.cover.ok)

.PHONY: all summary cover cover-summary check clean
all: $(PROOFS)
	@$(MAKE) --no-print-directory summary

cover: $(COVERS)
	@$(MAKE) --no-print-directory cover-summary

check: $(PROOFS) $(COVERS)
	@$(MAKE) --no-print-directory summary
	@$(MAKE) --no-print-directory cover-summary

define proof_rule
$(OUT)/$(1)-$(2).ok: proofs/$(1).c $(DEPS)
	@./run_proof.sh $(1) $(2) $(call bound_of,$(1),$(2)) $(call unwind,$(1),$(2)) $(OUT) $(CHECKS) $(OPTIONS)
	@touch $$@
$(OUT)/$(1)-$(2).cover.ok: proofs/$(1).c $(DEPS) unreachable_assertions.txt
	@PROOF_MODE=cover ./run_proof.sh $(1) $(2) $(call bound_of,$(1),$(2)) $(call unwind,$(1),$(2)) $(OUT) $(OPTIONS)
	@touch $$@
endef
$(foreach h,$(HARNESSES),$(foreach s,$(call schemes_of,$(h)),$(eval $(call proof_rule,$(h),$(s)))))

summary cover-summary:
	@printf '%-18s %-12s %5s %9s %s\n' harness scheme bound seconds result
	@$(foreach h,$(HARNESSES),for s in $(call schemes_of,$(h)); do h=$(h); \
	  f=$(OUT)/$$h-$$s$(if $(filter cover-summary,$@),.cover).result; \
	  if [ -f $$f ]; then awk -F'\t' '{ printf "%-18s %-12s %5s %9s %s\n", $$1, $$2, $$3, $$4, $$5 }' $$f; \
	  else printf '%-18s %-12s %5s %9s %s\n' $$h $$s - - 'NOT RUN'; fi; \
	done;)

clean:
	rm -rf $(OUT)
