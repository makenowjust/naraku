include ../../../config.mk
include $(TOP)sources.mk

OUT := $(TOP)build/builds/onigmo_programs

# The API of Onigmo with the encodings that the programs use, by sources.mk.
NARAKU_PROGRAM_ENCODINGS := ascii_8bit us_ascii utf_8 utf_16le utf_32be euc_jp euc_kr gb18030 shift_jis
NARAKU_PROGRAM_SOURCES := $(NARAKU_COMMON_SOURCES) $(NARAKU_LIGHT_PARSER_SOURCES) $(NARAKU_SYNTAX_SOURCES) \
  $(NARAKU_ENGINE_SOURCES) $(NARAKU_COMPILER_SOURCES) $(NARAKU_ONIGMO_SOURCES) \
  $(sort $(foreach e,$(NARAKU_PROGRAM_ENCODINGS),$(NARAKU_ENCODING_$(e)_SOURCES) $(NARAKU_ENCODING_$(e)_ONIGMO_SOURCES)))
NARAKU_OBJECTS := $(patsubst src/%.c,$(TOP)build/static/%.o,$(NARAKU_PROGRAM_SOURCES))

# git archive of k-takata/Onigmo at 9e0f7ceee0c5182d2e930334ca9d298e69d389d9.
ONIGMO_RELEASE := Onigmo-6.2.0
ONIGMO_DIR := $(OUT)/$(ONIGMO_RELEASE)
ONIGMO_SOURCES := regerror.c regparse.c regext.c regcomp.c regexec.c regenc.c regsyntax.c \
  regtrav.c regversion.c st.c enc/unicode.c enc/ascii.c enc/utf_8.c enc/utf_16be.c enc/utf_16le.c enc/utf_32be.c \
  enc/utf_32le.c enc/euc_jp.c enc/shift_jis.c enc/windows_31j.c enc/iso_8859_1.c enc/iso_8859_2.c enc/iso_8859_3.c \
  enc/iso_8859_4.c enc/iso_8859_5.c enc/iso_8859_6.c enc/iso_8859_7.c enc/iso_8859_8.c enc/iso_8859_9.c \
  enc/iso_8859_10.c enc/iso_8859_11.c enc/iso_8859_13.c enc/iso_8859_14.c enc/iso_8859_15.c enc/iso_8859_16.c \
  enc/euc_tw.c enc/euc_kr.c enc/big5.c enc/gb18030.c enc/koi8_r.c enc/koi8_u.c enc/windows_1250.c \
  enc/windows_1251.c enc/windows_1252.c enc/windows_1253.c enc/windows_1254.c enc/windows_1257.c
ONIGMO_OBJECTS := $(patsubst %.c,$(OUT)/onigmo/%.o,$(ONIGMO_SOURCES))
ONIGMO_FLAGS := -std=gnu99 -Ionigmo_config -I$(ONIGMO_DIR) -I$(ONIGMO_DIR)/enc/unicode -O2 -w

.PHONY: all clean naraku-objects

all: $(OUT)/naraku/onigmo_program $(OUT)/naraku/oniguruma_program $(OUT)/onigmo/onigmo_program

$(ONIGMO_DIR)/.unpacked: $(ONIGMO_RELEASE).tar.gz
	$(ECHO) "unpacking $<"
	$(Q) $(MAKEDIRS) $(OUT)
	$(Q) $(RMALL) $(ONIGMO_DIR)
	$(Q) tar -xzf $< -C $(OUT)
	$(Q) touch $@

naraku-objects:
	$(Q) $(GIVEN_FLAGS) $(MAKE) $(Q:@=-s) -C $(TOP) $(NARAKU_OBJECTS:$(TOP)%=%)

$(NARAKU_OBJECTS): naraku-objects
	@:

$(OUT)/naraku/%: %.c include/onigmo.h include/oniguruma.h $(NARAKU_OBJECTS)
	$(ECHO) "linking $(@:$(TOP)%=%)"
	$(Q) $(MAKEDIRS) $(@D)
	$(Q) $(CC) -Iinclude $(CPPFLAGS) $(CFLAGS) -o $@ $< $(NARAKU_OBJECTS)

$(OUT)/onigmo/%.o: $(ONIGMO_DIR)/.unpacked onigmo_config/config.h Makefile
	$(ECHO) "compiling $(@:$(TOP)%=%)"
	$(Q) $(MAKEDIRS) $(@D)
	$(Q) $(CC) $(ONIGMO_FLAGS) -c -o $@ $(ONIGMO_DIR)/$*.c

$(OUT)/onigmo/onigmo_program: onigmo_program.c $(ONIGMO_OBJECTS)
	$(ECHO) "linking $(@:$(TOP)%=%)"
	$(Q) $(MAKEDIRS) $(@D)
	$(Q) $(CC) -I$(ONIGMO_DIR) $(CFLAGS) -o $@ $< $(ONIGMO_OBJECTS)

clean:
	$(Q) $(RMALL) $(OUT)
