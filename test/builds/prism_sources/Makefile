# The sources for prism link alone: a program that uses them is linked with the
# objects of each list of the sources alone, so the link fails when a source of
# the list refers to a symbol out of it.
#
#   make            link the programs
#   make clean

include ../../../config.mk
include $(TOP)prism_sources.mk
include $(TOP)sources.mk

OUT := $(TOP)build/builds/prism_sources

# The objects are those of the library (build/static), which the Makefile of
# the root makes when they are missing or old.
library_objects = $(patsubst src/%.c,$(TOP)build/static/%.o,$(1))
FULL_OBJECTS := $(call library_objects,$(NARAKU_PRISM_BUILD_SOURCES))
MINIMAL_OBJECTS := $(call library_objects,$(NARAKU_PRISM_MINIMAL_BUILD_SOURCES))
API_OBJECTS := $(call library_objects,$(NARAKU_COMMON_SOURCES) $(NARAKU_SYNTAX_SOURCES) $(NARAKU_PRISM_SOURCES))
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
