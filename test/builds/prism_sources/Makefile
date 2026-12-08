# The sources for prism link with the objects of each list of the sources alone.

include ../../../config.mk
include $(TOP)prism_sources.mk
include $(TOP)sources.mk

OUT := $(TOP)build/builds/prism_sources

library_objects = $(patsubst src/%.c,$(TOP)build/static/%.o,$(1))
FULL_OBJECTS := $(call library_objects,$(NARAKU_PRISM_BUILD_SOURCES))
MINIMAL_OBJECTS := $(call library_objects,$(NARAKU_PRISM_MINIMAL_BUILD_SOURCES))
LIGHT_PARSER_ENCODING_SOURCES := $(foreach e,us_ascii utf_8 ascii_8bit,$(NARAKU_ENCODING_$(e)_SOURCES))
API_OBJECTS := $(call library_objects,$(NARAKU_COMMON_SOURCES) $(NARAKU_LIGHT_PARSER_SOURCES) $(LIGHT_PARSER_ENCODING_SOURCES) \
                 $(NARAKU_PRISM_SOURCES))
LIBRARY_OBJECTS := $(sort $(FULL_OBJECTS) $(MINIMAL_OBJECTS) $(API_OBJECTS))

.PHONY: all clean library-objects

all: $(OUT)/full $(OUT)/minimal $(OUT)/api

library-objects:
	$(Q) $(GIVEN_FLAGS) $(MAKE) $(Q:@=-s) -C $(TOP) $(LIBRARY_OBJECTS:$(TOP)%=%)

$(LIBRARY_OBJECTS): library-objects
	@:

$(OUT)/full: sources.c $(FULL_OBJECTS)
$(OUT)/minimal: minimal_sources.c $(MINIMAL_OBJECTS)
$(OUT)/api: sources.c $(API_OBJECTS)

$(OUT)/full $(OUT)/minimal $(OUT)/api:
	$(ECHO) "linking $(@:$(TOP)%=%)"
	$(Q) $(MAKEDIRS) $(@D)
	$(Q) $(CC) $(CPPFLAGS) $(CFLAGS) -o $@ $^

clean:
	$(Q) $(RMALL) $(OUT)
