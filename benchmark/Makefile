# The runners of the benchmarks, for the time and for the heap.
#
#   make             build the runners of this repository
#   make ROOT=DIR    build the runners of the revision of Naraku in DIR

ROOT := ..

.PHONY: all
all: $(ROOT)/build/benchmark-runner $(ROOT)/build/benchmark-runner-memory

include $(ROOT)/config.mk

TIME_DIR := $(ROOT)/build/benchmark-time
MEMORY_DIR := $(ROOT)/build/benchmark-memory
# Older revisions have the C sources in `benchmark/`.
RUNNER_DIR := $(or $(wildcard $(ROOT)/benchmark/src),$(ROOT)/benchmark)
ALLOCATOR_DIR := $(ROOT)/test/builds/xallocator

# The alignment makes the times less sensitive to the placement of the functions.
RUNNER_FLAGS := $(CFLAGS) -falign-functions=64
MEMORY_FLAGS := -DNARAKU_XALLOCATOR -I$(ALLOCATOR_DIR)
TIME_OBJECTS := $(patsubst $(ROOT)/src/%.c,$(TIME_DIR)/%.o,$(SOURCES))
MEMORY_OBJECTS := $(patsubst $(ROOT)/src/%.c,$(MEMORY_DIR)/%.o,$(SOURCES))
DEPS := Makefile $(ROOT)/config.mk $(HEADERS) $(GENERATED_HEADERS)

$(TIME_DIR)/compiler/compiler.o $(MEMORY_DIR)/compiler/compiler.o: $(COMPILER_PARTS)
$(TIME_DIR)/engine/match_find.o $(MEMORY_DIR)/engine/match_find.o: $(ROOT)/src/engine/match.c
$(TIME_DIR)/engine/pike_find.o $(MEMORY_DIR)/engine/pike_find.o: $(ROOT)/src/engine/pike.c
$(TIME_DIR)/engine/vm_find.o $(MEMORY_DIR)/engine/vm_find.o: $(ROOT)/src/engine/vm.c

$(TIME_DIR)/%.o: $(ROOT)/src/%.c $(DEPS)
	$(Q) $(MAKEDIRS) $(@D)
	$(Q) $(CC) $(CPPFLAGS) $(RUNNER_FLAGS) -c -o $@ $<

$(MEMORY_DIR)/%.o: $(ROOT)/src/%.c $(DEPS) $(ALLOCATOR_DIR)/naraku_xallocator.h
	$(Q) $(MAKEDIRS) $(@D)
	$(Q) $(CC) $(CPPFLAGS) $(MEMORY_FLAGS) $(RUNNER_FLAGS) -c -o $@ $<

$(ROOT)/build/benchmark-runner: $(RUNNER_DIR)/main.c $(TIME_OBJECTS)
	$(Q) $(CC) $(CPPFLAGS) $(RUNNER_FLAGS) $(LDFLAGS) -o $@ $^

$(ROOT)/build/benchmark-runner-memory: $(RUNNER_DIR)/main.c $(RUNNER_DIR)/memory.c $(MEMORY_OBJECTS)
	$(Q) $(CC) $(CPPFLAGS) $(MEMORY_FLAGS) $(RUNNER_FLAGS) $(LDFLAGS) -o $@ $^
