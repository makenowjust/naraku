# The API of Onigmo with the clock, the interrupt check and the timeout of the
# host (`-DNARAKU_ONIGMO_XCHECK`).

include ../../../config.mk
include $(TOP)sources.mk

OUT := $(TOP)build/builds/onigmo_xcheck
XCHECK_FLAGS := -DNARAKU_ONIGMO_XCHECK -I.

XCHECK_ENCODINGS := ascii_8bit us_ascii utf_8
XCHECK_SOURCES := $(NARAKU_COMMON_SOURCES) $(NARAKU_LIGHT_PARSER_SOURCES) $(NARAKU_SYNTAX_SOURCES) \
  $(NARAKU_ENGINE_SOURCES) $(NARAKU_COMPILER_SOURCES) $(NARAKU_ONIGMO_SOURCES) \
  $(sort $(foreach e,$(XCHECK_ENCODINGS),$(NARAKU_ENCODING_$(e)_SOURCES) $(NARAKU_ENCODING_$(e)_ONIGMO_SOURCES)))
NARAKU_OBJECTS := $(patsubst src/%.c,$(TOP)build/static/%.o,$(filter-out src/onigmo/api.c,$(XCHECK_SOURCES)))
OBJECTS := $(OUT)/api.o

.PHONY: all clean naraku-objects

all: $(OUT)/onigmo_xcheck

naraku-objects:
	$(Q) $(GIVEN_FLAGS) $(MAKE) $(Q:@=-s) -C $(TOP) $(NARAKU_OBJECTS:$(TOP)%=%)

$(NARAKU_OBJECTS): naraku-objects
	@:

$(OUT)/api.o: $(TOP)src/onigmo/api.c Makefile $(TOP)config.mk $(HEADERS) $(GENERATED_HEADERS) naraku_onigmo_xcheck.h
	$(ECHO) "compiling $(@:$(TOP)%=%)"
	$(Q) $(MAKEDIRS) $(@D)
	$(Q) $(CC) $(CPPFLAGS) $(XCHECK_FLAGS) $(CFLAGS) -c -o $@ $<

$(OUT)/onigmo_xcheck: onigmo_xcheck.c naraku_onigmo_xcheck.h $(OBJECTS) $(NARAKU_OBJECTS)
	$(ECHO) "linking $(@:$(TOP)%=%)"
	$(Q) $(MAKEDIRS) $(@D)
	$(Q) $(CC) $(CPPFLAGS) $(XCHECK_FLAGS) $(CFLAGS) -o $@ $< $(OBJECTS) $(NARAKU_OBJECTS)

clean:
	$(Q) $(RMALL) $(OUT)
