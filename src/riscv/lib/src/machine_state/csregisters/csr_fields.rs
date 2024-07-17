use crate::{
    bits::{Bits64, ConstantBits},
    machine_state::csregisters::xstatus::MStatus,
    state_backend::{
        AllocatedOf, Atom, BoolCell, BoolCellLayout, Cell, CellRead, CellWrite, ConstCell,
        ConstCellLayout, ConstCellValue, EnumCell, EnumCellLayout, Manager,
    },
};

use super::{
    xstatus::{ExtensionValue, MPPValue, SPPValue, XLenValue},
    CSRRepr, CSRegister, CSRegisters,
};

macro_rules! csregisters_boilerplate {
    (
        $struct_v:vis struct $struct_t:ident {
            #[sub_fields]
            $($subf:ident: $subt:ty, $sub_cell:ty, $sub_layout:ty, $sub_side_effect:ident;)*
            #[full_fields]
            $($name:ident: $field_t:ty, $field_cell:ty, $field_layout:ty,)*
        }
    ) => {
        individual_struct!($struct_v, $struct_t;; $($name, $field_cell,)* $($subf, $sub_cell,)*);
        individual_layout!(IndividualCSRegistersLayout;; $($field_layout,)* $($sub_layout,)*);
        impl_csregisters_field_ops!($($subf, $subt, $sub_side_effect,)*);
        impl_ops!($struct_t;; IndividualCSRegistersLayout;; $($name, $field_t, $field_cell,)* -- $($subf, $subt, $sub_cell,)*);
    };
}

macro_rules! impl_csregisters_field_ops {
    ($($subf:ident, $subt:ty, $side_effect:ident,)*) => {
        paste::paste! {
            impl<M: Manager> CSRegisters<M> {
                $(
                    pub fn [<read_ $subf>](&self) -> $subt {
                        self.registers.[<read_ $subf>]()
                    }

                    pub fn [<write_ $subf>](&mut self, value: $subt) {
                        $side_effect(self);
                        self.registers.[<write_ $subf>](value)
                    }

                    pub fn [<replace_ $subf>](&mut self, value: $subt) -> $subt {
                        $side_effect(self);
                        self.registers.[<replace_ $subf>](value)
                    }
                )*
            }
        }
    };
}

macro_rules! impl_ops {
    ($struct_t:ident;; $layout_alias:ident;; $($name:ident, $repr_t:ty, $cell_t:ty,)* -- $($subf:ident, $subt:ty, $sub_cell:ty,)*) => {
        impl<M: Manager> $struct_t<M> {
            individual_bind_fn!($layout_alias;; $struct_t;; $($name, $cell_t,)* $($subf, $sub_cell,)*);
            impl_raw_read_write_replace!($struct_t;; $($name, $repr_t,)* $($subf, $subt,)*);
            impl_match_basic_ops!(
                // This is where custom csr mappings are added
                mstatus => mstatus,
                sstatus => mstatus,
                frm => fcsr,
                fflags => fcsr,
                sie => mie,
                sip => mip,
                $($name => $name,)*
            );
        }
    };
}

macro_rules! impl_match_basic_ops {
    ($($csr_name:ident => $csr_truth:ident,)*) => {
        #[inline(always)]
        pub(super) fn general_raw_read(&self, csr: CSRegister) -> CSRRepr {
            paste::paste! {
                match csr {
                    $(  CSRegister::$csr_name => self.[<read_ $csr_truth>](), )*
                }
            }
        }

        #[inline(always)]
        pub(super) fn general_raw_write(&mut self, csr: CSRegister, value: CSRRepr) {
            paste::paste! {
                match csr {
                    $(  CSRegister::$csr_name => self.[<write_ $csr_truth>](value), )*
                }
            }
        }

        #[inline(always)]
        pub(super) fn general_raw_replace(&mut self, csr: CSRegister, value: CSRRepr) -> CSRRepr {
            paste::paste! {
                match csr {
                    $(  CSRegister::$csr_name => self.[<replace_ $csr_truth>](value), )*
                }
            }
        }
    };
}

macro_rules! impl_raw_read_write_replace {
    ($struct_t:ident;; $($name:ident, $repr_t:ty,)*) => {
        $(
            paste::paste! {
                #[inline(always)]
                pub fn [<read_ $name>](&self) -> $repr_t {
                    self.$name.read()
                }

                #[inline(always)]
                pub fn [<write_ $name>](&mut self, value: $repr_t) {
                    self.$name.write(value)
                }

                #[inline(always)]
                pub fn [<replace_ $name>](&mut self, value: $repr_t) -> $repr_t {
                    self.$name.replace(value)
                }
            }
        )*
    };
}

macro_rules! individual_struct {
    ($struct_v:vis, $struct_t:ident;; $($name:ident, $cell_repr:ty,)*) => {
        $struct_v struct $struct_t<M: Manager> {
            $($name: $cell_repr,)*
        }
    };
}

// XXX: Had to create more than a pair to get around the recursion limit
macro_rules! create_layout {
    ($t_a:ty,) => {
        $t_a
    };
    ($t_a:ty, $t_b:ty,) => {
        ($t_a, $t_b)
    };
    ($t_a:ty, $t_b:ty, $t_c:ty,) => {
        ($t_a, $t_b, $t_c)
    };
    ($t_a:ty, $t_b:ty, $t_c:ty, $($t_d:ty,)*) => {
        ($t_a, $t_b, $t_c, create_layout!($($t_d,)*))
    };
}

macro_rules! individual_layout {
    ($layout_alias:ident;; $($cell_repr:ty,)*) => {
        pub type $layout_alias = create_layout!($($cell_repr,)*);
    };
}

macro_rules! individual_bind_fn {
    ($layout_alias:ident;; $struct_t:ident;; $($name:ident, $cell_t:ty,)*) => {
        pub fn bind(space: AllocatedOf<$layout_alias, M>) -> $struct_t<M> {
            bind_fn_lets!(space;; $($name, $cell_t,)*);

            $struct_t {
                $($name,)*
            }
        }
    };
}

macro_rules! bind_fn_lets {
    ($space:ident;; $name_a:ident, $ty_a:ty,) => {
        let $name_a = <$ty_a>::bind($space);
    };
    ($space:ident;; $name_a:ident, $ty_a:ty, $name_b:ident, $ty_b:ty,) => {
        let $name_a = <$ty_a>::bind($space.0);
        let $name_b = <$ty_b>::bind($space.1);
    };
    ($space:ident;; $name_a:ident, $ty_a:ty, $name_b:ident, $ty_b:ty, $name_c:ident, $ty_c:ty,) => {
        let $name_a = <$ty_a>::bind($space.0);
        let $name_b = <$ty_b>::bind($space.1);
        let $name_c = <$ty_c>::bind($space.2);
    };
    ($space:ident;; $name_a:ident, $ty_a:ty, $name_b:ident, $ty_b:ty, $name_c:ident, $ty_c:ty, $($name:ident, $tys:ty,)*) => {
        let $name_a = <$ty_a>::bind($space.0);
        let $name_b = <$ty_b>::bind($space.1);
        let $name_c = <$ty_c>::bind($space.2);
        let space = $space.3;
        bind_fn_lets!(space;; $($name, $tys,)*)
    };
}

// This impl block is here for compatibility with the bits api,
// also as a translation layer between the mstatus api and the individual fields
impl<M: Manager> CSRegisterFields<M> {
    fn compute_sd(&self, fs: ExtensionValue, xs: ExtensionValue) -> bool {
        fs == ExtensionValue::Dirty || xs == ExtensionValue::Dirty
    }

    pub(super) fn read_mstatus(&self) -> CSRRepr {
        let fs = self.read_mstatus_fs();
        let xs = self.read_mstatus_xs();
        MStatus::new(
            ConstantBits::from_bits(0),
            self.read_mstatus_sie(),
            ConstantBits::from_bits(0),
            self.read_mstatus_mie(),
            ConstantBits::from_bits(0),
            self.read_mstatus_spie(),
            self.read_mstatus_ube(),
            self.read_mstatus_mpie(),
            self.read_mstatus_spp(),
            // In order to satisfy clippy dead code for read_mstatus_vs
            ConstantBits::from_bits(self.read_mstatus_vs().to_bits()),
            self.read_mstatus_mpp(),
            fs,
            xs,
            self.read_mstatus_mprv(),
            self.read_mstatus_sum(),
            self.read_mstatus_mxr(),
            self.read_mstatus_tvm(),
            self.read_mstatus_tw(),
            self.read_mstatus_tsr(),
            ConstantBits::from_bits(0),
            self.read_mstatus_uxl(),
            self.read_mstatus_sxl(),
            self.read_mstatus_sbe(),
            self.read_mstatus_mbe(),
            ConstantBits::from_bits(0),
            self.compute_sd(xs, fs),
        )
        .to_bits()
    }

    pub(super) fn write_mstatus(&mut self, value: CSRRepr) {
        let mstatus = MStatus::from_bits(value);
        self.write_mstatus_sie(mstatus.sie());
        self.write_mstatus_mie(mstatus.mie());
        self.write_mstatus_spie(mstatus.spie());
        self.write_mstatus_ube(mstatus.ube());
        self.write_mstatus_mpie(mstatus.mpie());
        self.write_mstatus_spp(mstatus.spp());
        // In order to satisfy clippy dead code for write_mstatus_vs
        self.write_mstatus_vs(ExtensionValue::default());
        self.write_mstatus_mpp(mstatus.mpp());
        self.write_mstatus_fs(mstatus.fs());
        self.write_mstatus_xs(mstatus.xs());
        self.write_mstatus_mprv(mstatus.mprv());
        self.write_mstatus_sum(mstatus.sum());
        self.write_mstatus_mxr(mstatus.mxr());
        self.write_mstatus_tvm(mstatus.tvm());
        self.write_mstatus_tw(mstatus.tw());
        self.write_mstatus_tsr(mstatus.tsr());
        self.write_mstatus_uxl(mstatus.uxl());
        self.write_mstatus_sxl(mstatus.sxl());
        self.write_mstatus_sbe(mstatus.sbe());
        self.write_mstatus_mbe(mstatus.mbe());
    }

    pub(super) fn replace_mstatus(&mut self, value: CSRRepr) -> CSRRepr {
        let mstatus = MStatus::from_bits(value);
        let sie = self.replace_mstatus_sie(mstatus.sie());
        let mie = self.replace_mstatus_mie(mstatus.mie());
        let spie = self.replace_mstatus_spie(mstatus.spie());
        let ube = self.replace_mstatus_ube(mstatus.ube());
        let mpie = self.replace_mstatus_mpie(mstatus.mpie());
        let spp = self.replace_mstatus_spp(mstatus.spp());
        // In order to satisfy clippy dead code for write_mstatus_vs
        let _ = self.replace_mstatus_vs(ExtensionValue::default());
        let mpp = self.replace_mstatus_mpp(mstatus.mpp());
        let fs = self.replace_mstatus_fs(mstatus.fs());
        let xs = self.replace_mstatus_xs(mstatus.xs());
        let mprv = self.replace_mstatus_mprv(mstatus.mprv());
        let sum = self.replace_mstatus_sum(mstatus.sum());
        let mxr = self.replace_mstatus_mxr(mstatus.mxr());
        let tvm = self.replace_mstatus_tvm(mstatus.tvm());
        let tw = self.replace_mstatus_tw(mstatus.tw());
        let tsr = self.replace_mstatus_tsr(mstatus.tsr());
        let uxl = self.replace_mstatus_uxl(mstatus.uxl());
        let sxl = self.replace_mstatus_sxl(mstatus.sxl());
        let sbe = self.replace_mstatus_sbe(mstatus.sbe());
        let mbe = self.replace_mstatus_mbe(mstatus.mbe());
        let sd = self.compute_sd(fs, xs);

        MStatus::new(
            ConstantBits::from_bits(0),
            sie,
            ConstantBits::from_bits(0),
            mie,
            ConstantBits::from_bits(0),
            spie,
            ube,
            mpie,
            spp,
            ConstantBits::from_bits(0),
            mpp,
            fs,
            xs,
            mprv,
            sum,
            mxr,
            tvm,
            tw,
            tsr,
            ConstantBits::from_bits(0),
            uxl,
            sxl,
            sbe,
            mbe,
            ConstantBits::from_bits(0),
            sd,
        )
        .to_bits()
    }
}

struct MStatusVS {}

impl ConstCellValue for MStatusVS {
    type ConstType = ExtensionValue;
    const VALUE: Self::ConstType = ExtensionValue::Off;
}

#[inline(always)]
fn invalidate_translation_cache(state: &mut CSRegisters<impl Manager>) {
    state.invalidate_cache()
}

#[inline(always)]
fn nothing(_state: &mut CSRegisters<impl Manager>) {}

csregisters_boilerplate!(
    pub(super) struct CSRegisterFields {
        #[sub_fields]
        mstatus_sie: bool, BoolCell<M>, BoolCellLayout, invalidate_translation_cache;
        mstatus_mie: bool, BoolCell<M>, BoolCellLayout, invalidate_translation_cache;
        mstatus_spie: bool, BoolCell<M>, BoolCellLayout, nothing;
        mstatus_ube: bool, BoolCell<M>, BoolCellLayout, nothing;
        mstatus_mpie: bool, BoolCell<M>, BoolCellLayout, nothing;
        mstatus_spp: SPPValue, EnumCell<SPPValue, u8, M>, EnumCellLayout<u8>, nothing;
        mstatus_vs: ExtensionValue, ConstCell<MStatusVS, M>, ConstCellLayout, nothing;
        mstatus_mpp: MPPValue, EnumCell<MPPValue, u8, M>, Atom<u8>, nothing;
        mstatus_fs: ExtensionValue, EnumCell<ExtensionValue, u8, M>, EnumCellLayout<u8>, nothing;
        mstatus_xs: ExtensionValue, EnumCell<ExtensionValue, u8, M>, EnumCellLayout<u8>, nothing;
        mstatus_mprv: bool, BoolCell<M>, BoolCellLayout, nothing;
        mstatus_sum: bool, BoolCell<M>, BoolCellLayout, nothing;
        mstatus_mxr: bool, BoolCell<M>, BoolCellLayout, nothing;
        mstatus_tvm: bool, BoolCell<M>, BoolCellLayout, nothing;
        mstatus_tw: bool, BoolCell<M>, BoolCellLayout, nothing;
        mstatus_tsr: bool, BoolCell<M>, BoolCellLayout, nothing;
        mstatus_uxl: XLenValue, EnumCell<XLenValue, u8, M>, EnumCellLayout<u8>, nothing;
        mstatus_sxl: XLenValue, EnumCell<XLenValue, u8, M>, EnumCellLayout<u8>, nothing;
        mstatus_sbe: bool, BoolCell<M>, BoolCellLayout, nothing;
        mstatus_mbe: bool, BoolCell<M>, BoolCellLayout, nothing;
        // mstatus_sd, bool // This value is a function of xs, fs, vs (a FunctionalCell?)
        #[full_fields]
        fcsr: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        cycle: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        time: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        instret: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hpmcounter3: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hpmcounter4: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hpmcounter5: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hpmcounter6: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hpmcounter7: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hpmcounter8: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hpmcounter9: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hpmcounter10: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hpmcounter11: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hpmcounter12: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hpmcounter13: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hpmcounter14: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hpmcounter15: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hpmcounter16: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hpmcounter17: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hpmcounter18: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hpmcounter19: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hpmcounter20: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hpmcounter21: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hpmcounter22: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hpmcounter23: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hpmcounter24: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hpmcounter25: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hpmcounter26: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hpmcounter27: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hpmcounter28: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hpmcounter29: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hpmcounter30: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hpmcounter31: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        stvec: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        scounteren: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        senvcfg: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        sscratch: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        sepc: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        scause: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        stval: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        satp: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        scontext: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hstatus: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hedeleg: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hideleg: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hie: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hcounteren: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hgeie: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        htval: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hip: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hvip: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        htinst: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hgeip: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        henvcfg: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hgatp: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        hcontext: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        htimedelta: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        vsstatus: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        vsie: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        vstvec: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        vsscratch: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        vsepc: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        vscause: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        vstval: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        vsip: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        vsatp: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mvendorid: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        marchid: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mimpid: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhartid: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mconfigptr: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        misa: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        medeleg: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mideleg: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mie: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mtvec: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mcounteren: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mscratch: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mepc: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mcause: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mtval: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mip: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mtinst: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mtval2: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        menvcfg: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mseccfg: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpcfg0: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpcfg2: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpcfg4: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpcfg6: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpcfg8: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpcfg10: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpcfg12: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpcfg14: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr0: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr1: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr2: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr3: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr4: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr5: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr6: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr7: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr8: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr9: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr10: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr11: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr12: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr13: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr14: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr15: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr16: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr17: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr18: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr19: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr20: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr21: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr22: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr23: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr24: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr25: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr26: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr27: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr28: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr29: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr30: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr31: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr32: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr33: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr34: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr35: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr36: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr37: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr38: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr39: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr40: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr41: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr42: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr43: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr44: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr45: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr46: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr47: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr48: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr49: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr50: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr51: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr52: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr53: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr54: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr55: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr56: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr57: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr58: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr59: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr60: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr61: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr62: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        pmpaddr63: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mnscratch: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mnepc: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mncause: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mnstatus: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mcycle: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        minstret: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmcounter3: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmcounter4: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmcounter5: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmcounter6: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmcounter7: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmcounter8: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmcounter9: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmcounter10: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmcounter11: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmcounter12: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmcounter13: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmcounter14: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmcounter15: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmcounter16: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmcounter17: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmcounter18: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmcounter19: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmcounter20: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmcounter21: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmcounter22: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmcounter23: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmcounter24: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmcounter25: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmcounter26: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmcounter27: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmcounter28: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmcounter29: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmcounter30: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmcounter31: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mcountinhibit: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmevent3: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmevent4: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmevent5: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmevent6: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmevent7: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmevent8: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmevent9: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmevent10: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmevent11: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmevent12: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmevent13: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmevent14: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmevent15: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmevent16: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmevent17: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmevent18: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmevent19: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmevent20: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmevent21: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmevent22: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmevent23: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmevent24: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmevent25: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmevent26: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmevent27: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmevent28: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmevent29: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmevent30: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mhpmevent31: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        tselect: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        tdata1: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        tdata2: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        tdata3: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        tcontrol: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        mcontext: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        dcsr: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        dpc: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        dscratch0: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
        dscratch1: CSRRepr, Cell<CSRRepr, M>, Atom<CSRRepr>,
    }
);
