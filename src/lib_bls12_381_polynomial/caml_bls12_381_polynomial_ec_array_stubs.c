/* MIT License
 * Copyright (c) 2022 Nomadic Labs <contact@nomadic-labs.com>
 *
 * Permission is hereby granted, free of charge, to any person obtaining a copy
 * of this software and associated documentation files (the "Software"), to deal
 * in the Software without restriction, including without limitation the rights
 * to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 * copies of the Software, and to permit persons to whom the Software is
 * furnished to do so, subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be included in
 * all copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 * AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 * OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 * SOFTWARE.
 */

#include "caml_bls12_381_stubs.h"
#include <caml/bigarray.h>
#include <caml/fail.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/signals.h>
#include <omp.h>
#include <stdlib.h>

/* Default cap on the number of OpenMP threads spawned by the parallel
   stubs in this file. Values past ~8 give diminishing returns on this
   codepath (the parallel fraction of prove_shards is ~77%, so the
   asymptote is hit quickly), and an uncapped default oversubscribes
   dense-core machines (e.g. 48 logical cores on a producer EPYC).
   An explicit OMP_NUM_THREADS still wins. */
#define BLS12_381_POLYNOMIAL_DEFAULT_THREAD_CAP 16

static int compute_num_threads(int loop_size) {
  int nt = omp_get_max_threads();
  if (getenv("OMP_NUM_THREADS") == NULL &&
      nt > BLS12_381_POLYNOMIAL_DEFAULT_THREAD_CAP) {
    nt = BLS12_381_POLYNOMIAL_DEFAULT_THREAD_CAP;
  }
  return nt < loop_size ? nt : loop_size;
}

CAMLprim value caml_bls12_381_polynomial_carray_g1_add_inplace_stubs(
    value carray_g1_1, value carray_g1_2, value size) {
  CAMLparam3(carray_g1_1, carray_g1_2, size);
  blst_p1 *carray_g1_1_c = Caml_ba_data_val(carray_g1_1);
  blst_p1 *carray_g1_2_c = Caml_ba_data_val(carray_g1_2);
  int size_c = Int_val(size);

  for (int i = 0; i < size_c; i++) {
    blst_p1_add_or_double(carray_g1_1_c + i, carray_g1_1_c + i,
                          carray_g1_2_c + i);
  }
  CAMLreturn(Val_unit);
}

CAMLprim value caml_bls12_381_polynomial_carray_g2_add_inplace_stubs(
    value carray_g2_1, value carray_g2_2, value size) {
  CAMLparam3(carray_g2_1, carray_g2_2, size);
  blst_p2 *carray_g2_1_c = Caml_ba_data_val(carray_g2_1);
  blst_p2 *carray_g2_2_c = Caml_ba_data_val(carray_g2_2);
  int size_c = Int_val(size);

  for (int i = 0; i < size_c; i++) {
    blst_p2_add_or_double(carray_g2_1_c + i, carray_g2_1_c + i,
                          carray_g2_2_c + i);
  }
  CAMLreturn(Val_unit);
}

CAMLprim value
caml_bls12_381_polynomial_evaluations_mul_arrays_g1_stubs(
    value res, value evaluations, value g1_arrays, value array_dimensions) {
  CAMLparam4(res, evaluations, array_dimensions, g1_arrays);
  int size_arrays_c = Int_val(Field(array_dimensions, 0));
  int size_array_c = Int_val(Field(array_dimensions, 1));

  /* Pre-resolve bigarray data pointers while still holding the OCaml
     runtime lock. Bigarray data pointers are stable for the bigarray's
     lifetime, so they remain valid after the lock is released. */
  blst_fr **evals = caml_stat_alloc(size_arrays_c * sizeof(*evals));
  blst_p1 **g1s = caml_stat_alloc(size_arrays_c * sizeof(*g1s));
  blst_p1 **ress = caml_stat_alloc(size_arrays_c * sizeof(*ress));
  for (int j = 0; j < size_arrays_c; j++) {
    evals[j] = (blst_fr *)Caml_ba_data_val(Field(evaluations, j));
    g1s[j] = (blst_p1 *)Caml_ba_data_val(Field(g1_arrays, j));
    ress[j] = (blst_p1 *)Caml_ba_data_val(Field(res, j));
  }

  const int nt = compute_num_threads(size_arrays_c);
  caml_enter_blocking_section();
#pragma omp parallel for schedule(static) num_threads(nt)
  for (int j = 0; j < size_arrays_c; j++) {
    blst_scalar scalar;
    byte le_scalar[32];
    blst_fr *eval = evals[j];
    blst_p1 *g1_array = g1s[j];
    blst_p1 *resj = ress[j];
    for (int i = 0; i < size_array_c; i++) {
      blst_scalar_from_fr(&scalar, eval + i);
      blst_lendian_from_scalar(le_scalar, &scalar);
      blst_p1_mult(resj + i, g1_array + i, le_scalar, 256);
    }
  }
  caml_leave_blocking_section();

  caml_stat_free(evals);
  caml_stat_free(g1s);
  caml_stat_free(ress);
  CAMLreturn(Val_unit);
}

CAMLprim value
caml_bls12_381_polynomial_evaluations_mul_arrays_g2_stubs(
    value res, value evaluations, value g2_arrays, value array_dimensions) {
  CAMLparam4(res, evaluations, array_dimensions, g2_arrays);
  int size_arrays_c = Int_val(Field(array_dimensions, 0));
  int size_array_c = Int_val(Field(array_dimensions, 1));

  blst_fr **evals = caml_stat_alloc(size_arrays_c * sizeof(*evals));
  blst_p2 **g2s = caml_stat_alloc(size_arrays_c * sizeof(*g2s));
  blst_p2 **ress = caml_stat_alloc(size_arrays_c * sizeof(*ress));
  for (int j = 0; j < size_arrays_c; j++) {
    evals[j] = (blst_fr *)Caml_ba_data_val(Field(evaluations, j));
    g2s[j] = (blst_p2 *)Caml_ba_data_val(Field(g2_arrays, j));
    ress[j] = (blst_p2 *)Caml_ba_data_val(Field(res, j));
  }

  const int nt = compute_num_threads(size_arrays_c);
  caml_enter_blocking_section();
#pragma omp parallel for schedule(static) num_threads(nt)
  for (int j = 0; j < size_arrays_c; j++) {
    blst_scalar scalar;
    byte le_scalar[32];
    blst_fr *eval = evals[j];
    blst_p2 *g2_array = g2s[j];
    blst_p2 *resj = ress[j];
    for (int i = 0; i < size_array_c; i++) {
      blst_scalar_from_fr(&scalar, eval + i);
      blst_lendian_from_scalar(le_scalar, &scalar);
      blst_p2_mult(resj + i, g2_array + i, le_scalar, 256);
    }
  }
  caml_leave_blocking_section();

  caml_stat_free(evals);
  caml_stat_free(g2s);
  caml_stat_free(ress);
  CAMLreturn(Val_unit);
}
