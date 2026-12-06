# The build with the allocator of the host (`-DNARAKU_XALLOCATOR`, see
# include/naraku/internal/allocator.h): the sources compiled with
# naraku_xallocator.h, whose functions keep the blocks alive.
#
# - src/: the objects (OBJECTS), none of which may call the allocator of the C
#   library;
# - xallocator: xallocator.c with the objects, which checks that the blocks
#   are freed with their sizes, also when an allocation fails.
#
#   make            compile the objects and link the program
#   make clean
#
# They are in build/builds/xallocator/ at the root of the repository;
# `rake test:builds` (../builds_test.rb) makes them, checks the symbols that
# the objects refer to, and runs the program.

include ../../../config.mk

OUT := $(TOP)build/builds/xallocator
XALLOCATOR_FLAGS := -DNARAKU_XALLOCATOR -I.
OBJECTS := $(patsubst $(TOP)src/%.c,$(OUT)/src/%.o,$(SOURCES))

.PHONY: all clean

all: $(OUT)/xallocator

$(OUT)/src/%.o: $(TOP)src/%.c Makefile $(TOP)config.mk $(HEADERS) $(GENERATED_HEADERS) naraku_xallocator.h
	$(ECHO) "compiling $(@:$(TOP)%=%)"
	$(Q) $(MAKEDIRS) $(@D)
	$(Q) $(CC) $(CPPFLAGS) $(XALLOCATOR_FLAGS) $(CFLAGS) -c -o $@ $<

$(OUT)/xallocator: xallocator.c naraku_xallocator.h $(OBJECTS)
	$(ECHO) "linking $(@:$(TOP)%=%)"
	$(Q) $(CC) $(CPPFLAGS) $(XALLOCATOR_FLAGS) $(CFLAGS) -o $@ xallocator.c $(OBJECTS)

clean:
	$(Q) $(RMALL) $(OUT)
