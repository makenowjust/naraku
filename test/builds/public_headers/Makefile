# The public headers (include/*.h and include/naraku/*.h) compile without the
# internal ones (include/naraku/internal/*.h): a translation unit that includes
# all the public headers (those of include/ first) is compiled, and the
# headers that it reads are listed (`-H`).
#
#   make            compile the translation unit
#   make clean
#
# The translation unit and the list (included.txt) are in
# build/builds/public_headers/ at the root of the repository; `rake
# test:builds` (../builds_test.rb) makes them, and checks that no header of the
# list is internal, and that naraku.h includes the public headers.

include ../../../config.mk

OUT := $(TOP)build/builds/public_headers
PUBLIC_HEADERS := $(sort $(wildcard $(TOP)include/*.h)) $(sort $(wildcard $(TOP)include/naraku/*.h))

.PHONY: all clean

# Made every time: the headers are not listed as they were when one is added
# or removed. When the translation unit does not compile, the errors are the
# lines of the list that are not of a header read (`. PATH`, `.. PATH`).
all:
	$(ECHO) "compiling $(OUT:$(TOP)%=%)/public_headers.c"
	$(Q) $(MAKEDIRS) $(OUT)
	$(Q) printf '#include <%s>\n' $(patsubst $(TOP)include/%,%,$(PUBLIC_HEADERS)) > $(OUT)/public_headers.c
	$(Q) $(CC) $(CPPFLAGS) $(CFLAGS) -fsyntax-only -H $(OUT)/public_headers.c > $(OUT)/included.txt 2>&1 || { grep -v '^\.\.* ' $(OUT)/included.txt >&2; exit 1; }

clean:
	$(Q) $(RMALL) $(OUT)
