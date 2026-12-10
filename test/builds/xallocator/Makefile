# The build with the allocator and the jumps of the host (`-DNARAKU_XALLOCATOR`
# and `-DNARAKU_XJMP`): no object may call the allocator of the C library.

include ../../../config.mk

OUT := $(TOP)build/builds/xallocator
XALLOCATOR_FLAGS := -DNARAKU_XALLOCATOR -DNARAKU_XJMP -I.
OBJECTS := $(patsubst $(TOP)src/%.c,$(OUT)/src/%.o,$(SOURCES))

.PHONY: all clean

all: $(OUT)/xallocator

$(OUT)/src/compiler/compiler.o: $(COMPILER_PARTS)

$(OUT)/src/%.o: $(TOP)src/%.c Makefile $(TOP)config.mk $(HEADERS) $(GENERATED_HEADERS) naraku_xallocator.h naraku_xjmp.h
	$(ECHO) "compiling $(@:$(TOP)%=%)"
	$(Q) $(MAKEDIRS) $(@D)
	$(Q) $(CC) $(CPPFLAGS) $(XALLOCATOR_FLAGS) $(CFLAGS) -c -o $@ $<

$(OUT)/xallocator: xallocator.c naraku_xallocator.h naraku_xjmp.h $(OBJECTS)
	$(ECHO) "linking $(@:$(TOP)%=%)"
	$(Q) $(CC) $(CPPFLAGS) $(XALLOCATOR_FLAGS) $(CFLAGS) -o $@ xallocator.c $(OBJECTS)

clean:
	$(Q) $(RMALL) $(OUT)
