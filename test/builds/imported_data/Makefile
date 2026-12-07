# The build with NARAKU_SHARED_DATA_IMPORTED, for a host whose libraries cannot
# point to the data of each other in a static initializer (MSVC with DLLs).

include ../../../config.mk
include $(TOP)sources.mk

OUT := $(TOP)build/builds/imported_data
IMPORTED_FLAGS := -DNARAKU_SHARED_DATA_IMPORTED

imported_objects = $(patsubst src/%.c,$(OUT)/src/%.o,$(1))

ENCODING_BASES := $(sort $(foreach e,$(NARAKU_ENCODINGS),$(NARAKU_ENCODING_$(e)_BASE)))
base_sources = $(sort $(foreach e,$(NARAKU_ENCODINGS),$(if $(filter $(1),$(NARAKU_ENCODING_$(e)_BASE)),$(NARAKU_ENCODING_$(e)_SOURCES))))
$(foreach b,$(ENCODING_BASES),$(eval BASE_OBJECTS_$(b) := $(call imported_objects,$(call base_sources,$(b)))))
BASE_OBJECTS := $(sort $(foreach b,$(ENCODING_BASES),$(BASE_OBJECTS_$(b))))

# A Unicode encoding, a replica of ASCII-8BIT, an encoding with its own compat
# charset, and a replica of Shift_JIS.
PROGRAM_ENCODINGS := utf_16le ibm437 iso_8859_2 mac_japanese
PROGRAM_SOURCES := $(NARAKU_COMMON_SOURCES) $(sort $(foreach e,$(PROGRAM_ENCODINGS),$(NARAKU_ENCODING_$(e)_SOURCES)))

LIBRARY_OBJECTS := $(patsubst src/%.c,$(TOP)build/static/%.o,$(PROGRAM_SOURCES))

.PHONY: all clean library-objects

all: $(BASE_OBJECTS) $(OUT)/imported $(OUT)/default

library-objects:
	$(Q) $(GIVEN_FLAGS) $(MAKE) $(Q:@=-s) -C $(TOP) $(LIBRARY_OBJECTS:$(TOP)%=%)

$(LIBRARY_OBJECTS): library-objects
	@:

$(OUT)/src/%.o: $(TOP)src/%.c Makefile $(TOP)config.mk $(HEADERS) $(GENERATED_HEADERS)
	$(ECHO) "compiling $(@:$(TOP)%=%)"
	$(Q) $(MAKEDIRS) $(@D)
	$(Q) $(CC) $(CPPFLAGS) $(IMPORTED_FLAGS) $(CFLAGS) -c -o $@ $<

$(OUT)/imported: imported.c $(call imported_objects,$(PROGRAM_SOURCES))
	$(ECHO) "linking $(@:$(TOP)%=%)"
	$(Q) $(MAKEDIRS) $(@D)
	$(Q) $(CC) $(CPPFLAGS) $(IMPORTED_FLAGS) $(CFLAGS) -o $@ $^

$(OUT)/default: imported.c $(LIBRARY_OBJECTS)
	$(ECHO) "linking $(@:$(TOP)%=%)"
	$(Q) $(MAKEDIRS) $(@D)
	$(Q) $(CC) $(CPPFLAGS) $(CFLAGS) -o $@ $^

clean:
	$(Q) $(RMALL) $(OUT)
