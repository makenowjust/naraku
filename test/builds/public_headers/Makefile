# The public headers compile without the internal ones: a translation unit that
# includes all of them is compiled, and the headers that it reads are listed
# (`-H`).
#
#   make            compile the translation unit
#   make clean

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
