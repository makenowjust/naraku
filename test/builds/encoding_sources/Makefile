# The sources by the encodings (sources.mk) link alone, for a host that builds
# the encodings apart, and the objects of their encodings of the API of Onigmo.

include ../../../config.mk
include $(TOP)sources.mk

OUT := $(TOP)build/builds/encoding_sources

ENCODING_SOURCES := $(sort $(foreach e,$(NARAKU_ENCODINGS),$(NARAKU_ENCODING_$(e)_SOURCES)))
ONIGMO_ENCODING_SOURCES := $(sort $(foreach e,$(NARAKU_ENCODINGS),$(NARAKU_ENCODING_$(e)_ONIGMO_SOURCES)))

library_objects = $(patsubst src/%.c,$(TOP)build/static/%.o,$(1))
COMMON_OBJECTS := $(call library_objects,$(NARAKU_COMMON_SOURCES))
LIGHT_PARSER_OBJECTS := $(call library_objects,$(NARAKU_LIGHT_PARSER_SOURCES))
SYNTAX_OBJECTS := $(call library_objects,$(NARAKU_SYNTAX_SOURCES))
# The encodings that the light parser returns.
LIGHT_PARSER_ENCODING_OBJECTS := $(call library_objects,$(foreach e,us_ascii utf_8 ascii_8bit,$(NARAKU_ENCODING_$(e)_SOURCES)))
ONIGMO_ENCODING_OBJECTS := $(call library_objects,$(ONIGMO_ENCODING_SOURCES))
LIBRARY_OBJECTS := $(COMMON_OBJECTS) $(LIGHT_PARSER_OBJECTS) $(SYNTAX_OBJECTS) $(call library_objects,$(ENCODING_SOURCES)) $(ONIGMO_ENCODING_OBJECTS)

.PHONY: all clean library-objects

all: $(addprefix $(OUT)/encodings/,$(NARAKU_ENCODINGS)) $(OUT)/light_parser $(OUT)/syntax $(ONIGMO_ENCODING_OBJECTS)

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

$(OUT)/light_parser: light_parser.c $(COMMON_OBJECTS) $(LIGHT_PARSER_OBJECTS) $(LIGHT_PARSER_ENCODING_OBJECTS)
$(OUT)/syntax: syntax.c $(COMMON_OBJECTS) $(LIGHT_PARSER_OBJECTS) $(SYNTAX_OBJECTS) $(LIGHT_PARSER_ENCODING_OBJECTS)

$(OUT)/light_parser $(OUT)/syntax:
	$(ECHO) "linking $(@:$(TOP)%=%)"
	$(Q) $(MAKEDIRS) $(@D)
	$(Q) $(CC) $(CPPFLAGS) $(CFLAGS) -o $@ $^

clean:
	$(Q) $(RMALL) $(OUT)
