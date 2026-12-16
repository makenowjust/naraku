#pragma once

#include "values.h"
#include "core.h"

// Native backing storage for fixed NROM banks. The two PRG windows may
// point to the same bank on 16 KiB cartridges.
typedef struct {
  uint8_t prg[0x8000];
  uint32_t chr[0x2000];
  oc_u8_array_t program;
  oc_u32_array_t patterns;
  bool chr_ram;
} cartridge_t;

static size_t cartridge_size(const void* ptr) {
  return sizeof(cartridge_t);
}

static const rb_data_type_t cartridge_type = {
  .wrap_struct_name = "Optcarrot::NativeCartridge",
  .function = {.dfree = RUBY_TYPED_DEFAULT_FREE, .dsize = cartridge_size},
  .flags = RUBY_TYPED_FREE_IMMEDIATELY,
};

static uint32_t checked_byte(VALUE value) {
  if (!FIXNUM_P(value) || (unsigned long)FIX2LONG(value) > 255) rb_raise(rb_eRangeError, "invalid byte");
  return (uint32_t)FIX2LONG(value);
}

static void read_bytes(uint32_t* to, VALUE array, long count) {
  Check_Type(array, T_ARRAY);
  if (RARRAY_LEN(array) < count) rb_raise(rb_eRangeError, "short byte array");
  for (long i = 0; i < count; i++) to[i] = checked_byte(RARRAY_AREF(array, i));
}

static void install_cartridge(VALUE cpu, VALUE ppu, VALUE rom) {
  VALUE holder = Qnil;
  if (rb_obj_class(rom) == rb_path2class("Optcarrot::ROM")) {
    cartridge_t* cart;
    holder = TypedData_Make_Struct(rb_cObject, cartridge_t, &cartridge_type, cart);
    VALUE banks = rb_ivar_get(rom, rb_intern("@prg_ref"));
    Check_Type(banks, T_ARRAY);
    if (RARRAY_LEN(banks) < 0x10000) rb_raise(rb_eRangeError, "short PRG map");
    for (int i = 0; i < 0x8000; i++) cart->prg[i] = (uint8_t)checked_byte(RARRAY_AREF(banks, i + 0x8000));
    cart->program = (oc_u8_array_t){cart->prg, 0x8000, 0x8000};
    cart->chr_ram = RTEST(rb_ivar_get(rom, rb_intern("@chr_ram")));
    if (!cart->chr_ram) read_bytes(cart->chr, unbox(host_chr_mem(box(ppu))), 0x2000);
    cart->patterns = (oc_u32_array_t){cart->chr, 0x2000, 0x2000};
  }
  rb_ivar_set(cpu, rb_intern("kikyo_cartridge"), holder);
  rb_ivar_set(ppu, rb_intern("kikyo_cartridge"), holder);
}

static cartridge_t* cartridge(VALUE holder) {
  if (NIL_P(holder)) return NULL;
  cartridge_t* cart;
  TypedData_Get_Struct(holder, cartridge_t, &cartridge_type, cart);
  return cart;
}
