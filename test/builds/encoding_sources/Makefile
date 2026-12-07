# The sources by the encodings (sources.mk) link alone, for a host that builds
# the encodings apart: programs are linked with the objects of some of the
# lists alone, so the link fails when a source of them refers to a symbol out
# of them.
#
#   make            link the programs
#   make clean

include ../../../config.mk
include $(TOP)sources.mk

OUT := $(TOP)build/builds/encoding_sources

# The sources of all the encodings: a source may be of several encodings.
ENCODING_SOURCES := $(sort $(foreach e,$(NARAKU_ENCODINGS),$(NARAKU_ENCODING_$(e)_SOURCES)))

# The objects are those of the library (build/static), which the Makefile of
# the root makes when they are missing or old.
library_objects = $(patsubst src/%.c,$(TOP)build/static/%.o,$(1))
COMMON_OBJECTS := $(call library_objects,$(NARAKU_COMMON_SOURCES))
SYNTAX_OBJECTS := $(call library_objects,$(NARAKU_SYNTAX_SOURCES))
LIBRARY_OBJECTS := $(COMMON_OBJECTS) $(SYNTAX_OBJECTS) $(call library_objects,$(ENCODING_SOURCES))

.PHONY: all clean library-objects

all: $(addprefix $(OUT)/encodings/,$(NARAKU_ENCODINGS)) $(OUT)/syntax

library-objects:
	$(Q) $(GIVEN_FLAGS) $(MAKE) $(Q:@=-s) -C $(TOP) $(LIBRARY_OBJECTS:$(TOP)%=%)

$(LIBRARY_OBJECTS): library-objects
	@:

define encoding_rules
$(OUT)/encodings/$(1): encoding.c $(COMMON_OBJECTS) $(call library_objects,$(NARAKU_ENCODING_$(1)_SOURCES))
	$$(ECHO) "linking $$(@:$(TOP)%=%)"
	$$(Q) $$(MAKEDIRS) $$(@D)
	$$(Q) $$(CC) $$(CPPFLAGS) $$(CFLAGS) -DNARAKU_CHECK_ENCODING=nk_encoding_$(1) -o $$@ $$^
endef
$(foreach e,$(NARAKU_ENCODINGS),$(eval $(call encoding_rules,$(e))))

$(OUT)/syntax: syntax.c $(COMMON_OBJECTS) $(SYNTAX_OBJECTS) $(call library_objects,$(NARAKU_ENCODING_utf_8_SOURCES))
	$(ECHO) "linking $(@:$(TOP)%=%)"
	$(Q) $(MAKEDIRS) $(@D)
	$(Q) $(CC) $(CPPFLAGS) $(CFLAGS) -o $@ $^

clean:
	$(Q) $(RMALL) $(OUT)
