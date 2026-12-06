# The build with NARAKU_SHARED_DATA_IMPORTED (include/naraku/internal/charset.h),
# for a host whose libraries cannot point to the data of each other in a static
# initializer (MSVC with DLLs): the common sources and the sources of the
# encodings (sources.mk) compiled with it.
#
# - src/: the objects. Those of the sources of the encodings of a base
#   (NARAKU_ENCODING_NAME_BASE, one library; BASE_OBJECTS_NAME here) must refer
#   only to the symbols they define: then no static initializer of a source of
#   an encoding takes the address of data that may be in another library. (The
#   objects have only data and the functions that store the addresses, so the
#   symbols they refer to are those of the initializers.) This cannot tell
#   that MSVC compiles them, but every address that is left is of the same
#   library, which is a constant for MSVC too.
# - imported and default: imported.c with the objects of the common sources
#   and of a few encodings, built with NARAKU_SHARED_DATA_IMPORTED (calling
#   the functions of NARAKU_INIT_ENCODINGS) and without it. They must print
#   the same answers.
#
#   make            compile the objects and link the programs
#   make clean
#
# They are in build/builds/imported_data/ at the root of the repository;
# `rake test:builds` (../builds_test.rb) makes them, checks the symbols of the
# objects of each base, and compares the answers of the programs.

include ../../../config.mk
include $(TOP)sources.mk

OUT := $(TOP)build/builds/imported_data
IMPORTED_FLAGS := -DNARAKU_SHARED_DATA_IMPORTED

imported_objects = $(patsubst src/%.c,$(OUT)/src/%.o,$(1))

# The bases, and the objects of the sources of the encodings of each.
ENCODING_BASES := $(sort $(foreach e,$(NARAKU_ENCODINGS),$(NARAKU_ENCODING_$(e)_BASE)))
base_sources = $(sort $(foreach e,$(NARAKU_ENCODINGS),$(if $(filter $(1),$(NARAKU_ENCODING_$(e)_BASE)),$(NARAKU_ENCODING_$(e)_SOURCES))))
$(foreach b,$(ENCODING_BASES),$(eval BASE_OBJECTS_$(b) := $(call imported_objects,$(call base_sources,$(b)))))
BASE_OBJECTS := $(sort $(foreach b,$(ENCODING_BASES),$(BASE_OBJECTS_$(b))))

# The encodings of imported.c: a Unicode encoding and a replica of ASCII-8BIT
# (with functions of NARAKU_INIT_ENCODINGS), an encoding with its own compat
# charset, and a replica of Shift_JIS (with the shared charset of Shift_JIS).
PROGRAM_ENCODINGS := utf_16le ibm437 iso_8859_2 mac_japanese
PROGRAM_SOURCES := $(NARAKU_COMMON_SOURCES) $(sort $(foreach e,$(PROGRAM_ENCODINGS),$(NARAKU_ENCODING_$(e)_SOURCES)))

# The objects of the program without NARAKU_SHARED_DATA_IMPORTED are those of
# the library (build/static), which the Makefile of the root makes when they
# are missing or old.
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
