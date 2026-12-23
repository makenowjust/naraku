bench_rules := $(lastword $(MAKEFILE_LIST))
# Older base revisions have the C sources in `benchmark/`.
bench_dir := $(if $(wildcard benchmark/src/main.c),benchmark/src,benchmark)
allocator_dir := test/builds/xallocator
bench_flags := $(CFLAGS) -falign-functions=64
memory_flags := -DNARAKU_XALLOCATOR -I$(allocator_dir)
time_objects := $(patsubst src/%.c,build/benchmark-time/%.o,$(SOURCES))
memory_objects := $(patsubst src/%.c,build/benchmark-memory/%.o,$(SOURCES))
bench_deps := Makefile config.mk $(HEADERS) $(GENERATED_HEADERS) $(bench_rules)

build/benchmark-time/compiler/compiler.o build/benchmark-memory/compiler/compiler.o: $(COMPILER_PARTS)
build/benchmark-time/engine/match_find.o build/benchmark-memory/engine/match_find.o: src/engine/match.c
build/benchmark-time/engine/pike_find.o build/benchmark-memory/engine/pike_find.o: src/engine/pike.c
build/benchmark-time/engine/vm_find.o build/benchmark-memory/engine/vm_find.o: src/engine/vm.c

build/benchmark-time/%.o: src/%.c $(bench_deps)
	$(Q) $(MAKEDIRS) $(@D)
	$(Q) $(CC) $(CPPFLAGS) $(bench_flags) -c -o $@ $<

build/benchmark-memory/%.o: src/%.c $(bench_deps) $(allocator_dir)/naraku_xallocator.h
	$(Q) $(MAKEDIRS) $(@D)
	$(Q) $(CC) $(CPPFLAGS) $(memory_flags) $(bench_flags) -c -o $@ $<

build/benchmark-runner: $(bench_dir)/main.c $(time_objects)
	$(Q) $(CC) $(CPPFLAGS) $(bench_flags) $(LDFLAGS) -o $@ $^

build/benchmark-runner-memory: $(bench_dir)/main.c $(bench_dir)/memory.c $(memory_objects)
	$(Q) $(CC) $(CPPFLAGS) $(memory_flags) $(bench_flags) $(LDFLAGS) -o $@ $^
