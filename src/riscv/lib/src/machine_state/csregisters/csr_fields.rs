use crate::state_backend::{AllocatedOf, Atom, Cell, CellRead, CellWrite, Manager};

use super::{CSRRepr, CSRegister};

macro_rules! csregisters_boilerplate {
    (
        $struct_v:vis struct $struct_t:ident {
            $($name:ident: $cell_repr:ty,)*
        }
    ) => {
        individual_struct!($struct_v, $struct_t;; $($name, $cell_repr,)*);
        individual_layout!(IndividualCSRegistersLayout;; $($cell_repr),*);
        impl_ops!($struct_t;; IndividualCSRegistersLayout;; $($name, $cell_repr,)*);
    };
}

macro_rules! impl_ops {
    ($struct_t:ident;; $layout_alias:ident;; $($name:ident, $repr_t:ty,)*) => {
        impl<M: Manager> $struct_t<M> {
            individual_bind_fn!($layout_alias;; $struct_t;; $($name,)*);
            impl_raw_read_write_replace!($struct_t;; $($name, $repr_t,)*);
            impl_match_basic_ops!(
                // This is where custom csr mappings are added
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
        pub fn general_raw_read(&self, csr: CSRegister) -> CSRRepr {
            paste::paste! {
                match csr {
                    $(  CSRegister::$csr_name => self.[<read_ $csr_truth>](), )*
                }
            }
        }

        #[inline(always)]
        pub fn general_raw_write(&mut self, csr: CSRegister, value: CSRRepr) {
            paste::paste! {
                match csr {
                    $(  CSRegister::$csr_name => self.[<write_ $csr_truth>](value), )*
                }
            }
        }

        #[inline(always)]
        pub fn general_raw_replace(&mut self, csr: CSRegister, value: CSRRepr) -> CSRRepr {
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
            $($name: Cell<$cell_repr, M>,)*
        }
    };
}

// XXX: Had to create more than a pair to get around the recursion limit
macro_rules! create_layout {
    ($t_a:ty,) => {
        Atom<$t_a>
    };
    ($t_a:ty, $t_b:ty,) => {
        (Atom<$t_a>, Atom<$t_b>)
    };
    ($t_a:ty, $t_b:ty, $t_c:ty,) => {
        (Atom<$t_a>, Atom<$t_b>, Atom<$t_c>)
    };
    ($t_a:ty, $t_b:ty, $t_c:ty, $($t_d:ty,)*) => {
        (Atom<$t_a>, Atom<$t_b>, Atom<$t_c>, create_layout!($($t_d,)*))
    };
}

macro_rules! individual_layout {
    ($layout_alias:ident;; $($cell_repr:ty),*) => {
        pub type $layout_alias = create_layout!($($cell_repr,)*);
    };
}

macro_rules! individual_bind_fn {
    ($layout_alias:ident;; $struct_t:ident;; $($name:ident,)*) => {
        pub fn bind(space: AllocatedOf<$layout_alias, M>) -> $struct_t<M> {
            bind_fn_lets!(space;; $($name,)*);

            $struct_t {
                $($name,)*
            }
        }
    };
}

macro_rules! bind_fn_lets {
    ($space:ident;; $name_a:ident,) => {
        let $name_a = $space;
    };
    ($space:ident;; $name_a:ident, $name_b:ident,) => {
        let $name_a = $space.0;
        let $name_b = $space.1;
    };
    ($space:ident;; $name_a:ident, $name_b:ident, $name_c:ident,) => {
        let $name_a = $space.0;
        let $name_b = $space.1;
        let $name_c = $space.2;
    };
    ($space:ident;; $name_a:ident, $name_b:ident, $name_c:ident, $($name:ident,)*) => {
        let $name_a = $space.0;
        let $name_b = $space.1;
        let $name_c = $space.2;
        let space = $space.3;
        bind_fn_lets!(space;; $($name,)*)
    };
}

csregisters_boilerplate!(
    pub(super) struct CSRegisterFields {
        fcsr: CSRRepr,
        cycle: CSRRepr,
        time: CSRRepr,
        instret: CSRRepr,
        hpmcounter3: CSRRepr,
        hpmcounter4: CSRRepr,
        hpmcounter5: CSRRepr,
        hpmcounter6: CSRRepr,
        hpmcounter7: CSRRepr,
        hpmcounter8: CSRRepr,
        hpmcounter9: CSRRepr,
        hpmcounter10: CSRRepr,
        hpmcounter11: CSRRepr,
        hpmcounter12: CSRRepr,
        hpmcounter13: CSRRepr,
        hpmcounter14: CSRRepr,
        hpmcounter15: CSRRepr,
        hpmcounter16: CSRRepr,
        hpmcounter17: CSRRepr,
        hpmcounter18: CSRRepr,
        hpmcounter19: CSRRepr,
        hpmcounter20: CSRRepr,
        hpmcounter21: CSRRepr,
        hpmcounter22: CSRRepr,
        hpmcounter23: CSRRepr,
        hpmcounter24: CSRRepr,
        hpmcounter25: CSRRepr,
        hpmcounter26: CSRRepr,
        hpmcounter27: CSRRepr,
        hpmcounter28: CSRRepr,
        hpmcounter29: CSRRepr,
        hpmcounter30: CSRRepr,
        hpmcounter31: CSRRepr,
        stvec: CSRRepr,
        scounteren: CSRRepr,
        senvcfg: CSRRepr,
        sscratch: CSRRepr,
        sepc: CSRRepr,
        scause: CSRRepr,
        stval: CSRRepr,
        satp: CSRRepr,
        scontext: CSRRepr,
        hstatus: CSRRepr,
        hedeleg: CSRRepr,
        hideleg: CSRRepr,
        hie: CSRRepr,
        hcounteren: CSRRepr,
        hgeie: CSRRepr,
        htval: CSRRepr,
        hip: CSRRepr,
        hvip: CSRRepr,
        htinst: CSRRepr,
        hgeip: CSRRepr,
        henvcfg: CSRRepr,
        hgatp: CSRRepr,
        hcontext: CSRRepr,
        htimedelta: CSRRepr,
        vsstatus: CSRRepr,
        vsie: CSRRepr,
        vstvec: CSRRepr,
        vsscratch: CSRRepr,
        vsepc: CSRRepr,
        vscause: CSRRepr,
        vstval: CSRRepr,
        vsip: CSRRepr,
        vsatp: CSRRepr,
        mvendorid: CSRRepr,
        marchid: CSRRepr,
        mimpid: CSRRepr,
        mhartid: CSRRepr,
        mconfigptr: CSRRepr,
        mstatus: CSRRepr,
        misa: CSRRepr,
        medeleg: CSRRepr,
        mideleg: CSRRepr,
        mie: CSRRepr,
        mtvec: CSRRepr,
        mcounteren: CSRRepr,
        mscratch: CSRRepr,
        mepc: CSRRepr,
        mcause: CSRRepr,
        mtval: CSRRepr,
        mip: CSRRepr,
        mtinst: CSRRepr,
        mtval2: CSRRepr,
        menvcfg: CSRRepr,
        mseccfg: CSRRepr,
        pmpcfg0: CSRRepr,
        pmpcfg2: CSRRepr,
        pmpcfg4: CSRRepr,
        pmpcfg6: CSRRepr,
        pmpcfg8: CSRRepr,
        pmpcfg10: CSRRepr,
        pmpcfg12: CSRRepr,
        pmpcfg14: CSRRepr,
        pmpaddr0: CSRRepr,
        pmpaddr1: CSRRepr,
        pmpaddr2: CSRRepr,
        pmpaddr3: CSRRepr,
        pmpaddr4: CSRRepr,
        pmpaddr5: CSRRepr,
        pmpaddr6: CSRRepr,
        pmpaddr7: CSRRepr,
        pmpaddr8: CSRRepr,
        pmpaddr9: CSRRepr,
        pmpaddr10: CSRRepr,
        pmpaddr11: CSRRepr,
        pmpaddr12: CSRRepr,
        pmpaddr13: CSRRepr,
        pmpaddr14: CSRRepr,
        pmpaddr15: CSRRepr,
        pmpaddr16: CSRRepr,
        pmpaddr17: CSRRepr,
        pmpaddr18: CSRRepr,
        pmpaddr19: CSRRepr,
        pmpaddr20: CSRRepr,
        pmpaddr21: CSRRepr,
        pmpaddr22: CSRRepr,
        pmpaddr23: CSRRepr,
        pmpaddr24: CSRRepr,
        pmpaddr25: CSRRepr,
        pmpaddr26: CSRRepr,
        pmpaddr27: CSRRepr,
        pmpaddr28: CSRRepr,
        pmpaddr29: CSRRepr,
        pmpaddr30: CSRRepr,
        pmpaddr31: CSRRepr,
        pmpaddr32: CSRRepr,
        pmpaddr33: CSRRepr,
        pmpaddr34: CSRRepr,
        pmpaddr35: CSRRepr,
        pmpaddr36: CSRRepr,
        pmpaddr37: CSRRepr,
        pmpaddr38: CSRRepr,
        pmpaddr39: CSRRepr,
        pmpaddr40: CSRRepr,
        pmpaddr41: CSRRepr,
        pmpaddr42: CSRRepr,
        pmpaddr43: CSRRepr,
        pmpaddr44: CSRRepr,
        pmpaddr45: CSRRepr,
        pmpaddr46: CSRRepr,
        pmpaddr47: CSRRepr,
        pmpaddr48: CSRRepr,
        pmpaddr49: CSRRepr,
        pmpaddr50: CSRRepr,
        pmpaddr51: CSRRepr,
        pmpaddr52: CSRRepr,
        pmpaddr53: CSRRepr,
        pmpaddr54: CSRRepr,
        pmpaddr55: CSRRepr,
        pmpaddr56: CSRRepr,
        pmpaddr57: CSRRepr,
        pmpaddr58: CSRRepr,
        pmpaddr59: CSRRepr,
        pmpaddr60: CSRRepr,
        pmpaddr61: CSRRepr,
        pmpaddr62: CSRRepr,
        pmpaddr63: CSRRepr,
        mnscratch: CSRRepr,
        mnepc: CSRRepr,
        mncause: CSRRepr,
        mnstatus: CSRRepr,
        mcycle: CSRRepr,
        minstret: CSRRepr,
        mhpmcounter3: CSRRepr,
        mhpmcounter4: CSRRepr,
        mhpmcounter5: CSRRepr,
        mhpmcounter6: CSRRepr,
        mhpmcounter7: CSRRepr,
        mhpmcounter8: CSRRepr,
        mhpmcounter9: CSRRepr,
        mhpmcounter10: CSRRepr,
        mhpmcounter11: CSRRepr,
        mhpmcounter12: CSRRepr,
        mhpmcounter13: CSRRepr,
        mhpmcounter14: CSRRepr,
        mhpmcounter15: CSRRepr,
        mhpmcounter16: CSRRepr,
        mhpmcounter17: CSRRepr,
        mhpmcounter18: CSRRepr,
        mhpmcounter19: CSRRepr,
        mhpmcounter20: CSRRepr,
        mhpmcounter21: CSRRepr,
        mhpmcounter22: CSRRepr,
        mhpmcounter23: CSRRepr,
        mhpmcounter24: CSRRepr,
        mhpmcounter25: CSRRepr,
        mhpmcounter26: CSRRepr,
        mhpmcounter27: CSRRepr,
        mhpmcounter28: CSRRepr,
        mhpmcounter29: CSRRepr,
        mhpmcounter30: CSRRepr,
        mhpmcounter31: CSRRepr,
        mcountinhibit: CSRRepr,
        mhpmevent3: CSRRepr,
        mhpmevent4: CSRRepr,
        mhpmevent5: CSRRepr,
        mhpmevent6: CSRRepr,
        mhpmevent7: CSRRepr,
        mhpmevent8: CSRRepr,
        mhpmevent9: CSRRepr,
        mhpmevent10: CSRRepr,
        mhpmevent11: CSRRepr,
        mhpmevent12: CSRRepr,
        mhpmevent13: CSRRepr,
        mhpmevent14: CSRRepr,
        mhpmevent15: CSRRepr,
        mhpmevent16: CSRRepr,
        mhpmevent17: CSRRepr,
        mhpmevent18: CSRRepr,
        mhpmevent19: CSRRepr,
        mhpmevent20: CSRRepr,
        mhpmevent21: CSRRepr,
        mhpmevent22: CSRRepr,
        mhpmevent23: CSRRepr,
        mhpmevent24: CSRRepr,
        mhpmevent25: CSRRepr,
        mhpmevent26: CSRRepr,
        mhpmevent27: CSRRepr,
        mhpmevent28: CSRRepr,
        mhpmevent29: CSRRepr,
        mhpmevent30: CSRRepr,
        mhpmevent31: CSRRepr,
        tselect: CSRRepr,
        tdata1: CSRRepr,
        tdata2: CSRRepr,
        tdata3: CSRRepr,
        tcontrol: CSRRepr,
        mcontext: CSRRepr,
        dcsr: CSRRepr,
        dpc: CSRRepr,
        dscratch0: CSRRepr,
        dscratch1: CSRRepr,
    }
);
