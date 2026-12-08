include ../../../config.mk

OUT := $(TOP)build/builds/onigmo_programs
LIBRARY := $(TOP)build/libnaraku.a

ONIGMO_SOURCES := $(addprefix onigmo/,regerror.c regparse.c regext.c regcomp.c regexec.c regenc.c regsyntax.c \
  regtrav.c regversion.c st.c enc/unicode.c enc/ascii.c enc/utf_8.c enc/utf_16be.c enc/utf_16le.c enc/utf_32be.c \
  enc/utf_32le.c enc/euc_jp.c enc/shift_jis.c enc/windows_31j.c enc/iso_8859_1.c enc/iso_8859_2.c enc/iso_8859_3.c \
  enc/iso_8859_4.c enc/iso_8859_5.c enc/iso_8859_6.c enc/iso_8859_7.c enc/iso_8859_8.c enc/iso_8859_9.c \
  enc/iso_8859_10.c enc/iso_8859_11.c enc/iso_8859_13.c enc/iso_8859_14.c enc/iso_8859_15.c enc/iso_8859_16.c \
  enc/euc_tw.c enc/euc_kr.c enc/big5.c enc/gb18030.c enc/koi8_r.c enc/koi8_u.c enc/windows_1250.c \
  enc/windows_1251.c enc/windows_1252.c enc/windows_1253.c enc/windows_1254.c enc/windows_1257.c)
ONIGMO_OBJECTS := $(patsubst onigmo/%.c,$(OUT)/onigmo/%.o,$(ONIGMO_SOURCES))
ONIGMO_FLAGS := -std=gnu99 -Ionigmo_config -Ionigmo -Ionigmo/enc/unicode -O2 -w

.PHONY: all clean library

all: $(OUT)/naraku/onigmo_program $(OUT)/naraku/oniguruma_program $(OUT)/onigmo/onigmo_program

ifeq ($(wildcard onigmo/onigmo.h),)
$(error test/builds/onigmo_programs/onigmo is missing: run `git submodule update --init`)
endif

library:
	$(Q) $(GIVEN_FLAGS) $(MAKE) $(Q:@=-s) -C $(TOP) build/libnaraku.a

$(LIBRARY): library
	@:

$(OUT)/naraku/%: %.c include/onigmo.h include/oniguruma.h $(LIBRARY)
	$(ECHO) "linking $(@:$(TOP)%=%)"
	$(Q) $(MAKEDIRS) $(@D)
	$(Q) $(CC) -Iinclude $(CPPFLAGS) $(CFLAGS) -o $@ $< $(LIBRARY)

$(OUT)/onigmo/%.o: onigmo/%.c onigmo_config/config.h
	$(ECHO) "compiling $(@:$(TOP)%=%)"
	$(Q) $(MAKEDIRS) $(@D)
	$(Q) $(CC) $(ONIGMO_FLAGS) -c -o $@ $<

$(OUT)/onigmo/onigmo_program: onigmo_program.c $(ONIGMO_OBJECTS)
	$(ECHO) "linking $(@:$(TOP)%=%)"
	$(Q) $(MAKEDIRS) $(@D)
	$(Q) $(CC) -Ionigmo $(CFLAGS) -o $@ $< $(ONIGMO_OBJECTS)

clean:
	$(Q) $(RMALL) $(OUT)
