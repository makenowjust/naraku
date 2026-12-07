# The public headers compile without the internal ones.

include ../../../config.mk

OUT := $(TOP)build/builds/public_headers
PUBLIC_HEADERS := $(sort $(wildcard $(TOP)include/*.h)) $(sort $(wildcard $(TOP)include/naraku/*.h))

.PHONY: all clean

# Made every time: the list changes when a header is added or removed.
all:
	$(ECHO) "compiling $(OUT:$(TOP)%=%)/public_headers.c"
	$(Q) $(MAKEDIRS) $(OUT)
	$(Q) printf '#include <%s>\n' $(patsubst $(TOP)include/%,%,$(PUBLIC_HEADERS)) > $(OUT)/public_headers.c
	$(Q) $(CC) $(CPPFLAGS) $(CFLAGS) -fsyntax-only -H $(OUT)/public_headers.c > $(OUT)/included.txt 2>&1 || { grep -v '^\.\.* ' $(OUT)/included.txt >&2; exit 1; }

clean:
	$(Q) $(RMALL) $(OUT)
