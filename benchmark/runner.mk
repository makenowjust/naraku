runner := $(dir $(lastword $(MAKEFILE_LIST)))main.c

build/benchmark-runner: $(runner) build/libnaraku.a
	$(CC) $(CPPFLAGS) $(CFLAGS) $(LDFLAGS) -o $@ $^

bench_dir := $(dir $(runner))
allocator_dir := $(bench_dir)../test/builds/xallocator
memory_flags := -DNARAKU_XALLOCATOR -I$(allocator_dir)
memory_objects := $(patsubst src/%.c,build/benchmark-memory/%.o,$(SOURCES))

build/benchmark-memory/compiler/compiler.o: $(COMPILER_PARTS)
build/benchmark-memory/engine/finding.o: src/engine/matching.c
build/benchmark-memory/engine/pike_find.o: src/engine/pike.c
build/benchmark-memory/engine/vm_find.o: src/engine/vm.c

build/benchmark-memory/%.o: src/%.c Makefile config.mk $(HEADERS) $(GENERATED_HEADERS) $(bench_dir)runner.mk $(allocator_dir)/naraku_xallocator.h
	$(Q) $(MAKEDIRS) $(@D)
	$(Q) $(CC) $(CPPFLAGS) $(memory_flags) $(CFLAGS) -c -o $@ $<

build/benchmark-runner-memory: $(runner) $(bench_dir)memory.c $(memory_objects)
	$(Q) $(CC) $(CPPFLAGS) $(memory_flags) $(CFLAGS) $(LDFLAGS) -o $@ $^
