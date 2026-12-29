# Shared by the Makefile of the root and test/builds/*/Makefile.

# The root of the repository, ending in `/`, or empty in the root.
TOP := $(filter-out ./,$(dir $(lastword $(MAKEFILE_LIST))))

# V=0 quiet, V=1 verbose. Other values don't work.
V = 0
V0 = $(V:0=)
Q1 = $(V:1=)
Q = $(Q1:0=@)
ECHO1 = $(V:1=@ :)
ECHO = $(ECHO1:0=@ echo)

MAKEDIRS ?= mkdir -p
RMALL ?= rm -f -r

HEADERS := $(wildcard $(TOP)include/*.h $(TOP)include/naraku/*.h $(TOP)include/naraku/internal/*.h $(TOP)include/naraku/internal/*/*.h) $(TOP)src/encoding/scheme/common.h
HEADERS += $(TOP)src/engine/vm_dispatch.h
GENERATED_HEADERS := $(wildcard $(TOP)src/*/generated/*.h $(TOP)src/*/*/generated/*.h)
# src/compiler/compiler.c includes the generated sources of the compiler and
# its runtime, which are not compiled alone.
COMPILER_PARTS := $(wildcard $(TOP)src/compiler/generated/*.c $(TOP)src/compiler/generated/*/*.c $(TOP)src/compiler/generated/*/*/*.c) $(TOP)src/compiler/runtime.c
SOURCES := $(filter-out $(COMPILER_PARTS),$(wildcard $(TOP)src/*.c $(TOP)src/*/*.c $(TOP)src/*/*/*.c $(TOP)src/*/*/*/*.c $(TOP)src/*/*/*/*/*.c))

CC ?= cc
AR ?= ar

# Compiler flags: those of Naraku, then the flags given to make.
GIVEN_CPPFLAGS := $(CPPFLAGS)
GIVEN_CFLAGS := $(CFLAGS)
CPPFLAGS := -I$(TOP)include $(CPPFLAGS)
CFLAGS := -g -O2 -std=c99 -Wall -Werror -Wextra -Wpedantic -Wundef -Wconversion -Wno-missing-braces -fPIC -fvisibility=hidden -Wimplicit-fallthrough $(CFLAGS)
ARFLAGS ?= -r$(V0:1=v)

ASSERTIONS_FLAGS := -DNARAKU_ASSERTIONS

# The flags as given, for a `$(MAKE) -C`, which puts its own flags before them.
GIVEN_FLAGS = CPPFLAGS='$(GIVEN_CPPFLAGS)' CFLAGS='$(GIVEN_CFLAGS)'

# `make print-NAME` prints the value of the variable NAME.
print-%:
	@: $(info $($*))
