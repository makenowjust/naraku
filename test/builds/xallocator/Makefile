# The build with the allocator of the host (`-DNARAKU_XALLOCATOR`): the sources
# compiled with naraku_xallocator.h, whose functions keep the blocks alive. No
# object may call the allocator of the C library.
#
#   make            compile the objects and link the program
#   make clean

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
