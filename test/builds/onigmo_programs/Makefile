include ../../../config.mk

OUT := $(TOP)build/builds/onigmo_programs
LIBRARY := $(TOP)build/libnaraku.a

.PHONY: all clean library

all: $(OUT)/naraku/onigmo_program $(OUT)/naraku/oniguruma_program

library:
	$(Q) $(GIVEN_FLAGS) $(MAKE) $(Q:@=-s) -C $(TOP) build/libnaraku.a

$(LIBRARY): library
	@:

$(OUT)/naraku/%: %.c include/onigmo.h include/oniguruma.h $(LIBRARY)
	$(ECHO) "linking $(@:$(TOP)%=%)"
	$(Q) $(MAKEDIRS) $(@D)
	$(Q) $(CC) -Iinclude $(CPPFLAGS) $(CFLAGS) -o $@ $< $(LIBRARY)

clean:
	$(Q) $(RMALL) $(OUT)
