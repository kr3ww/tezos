use alloc::collections::btree_map::{BTreeMap, Iter};
use alloc::collections::btree_set::BTreeSet;
use primitive_types::{H160, H256};

#[derive(Eq, Clone, PartialOrd, PartialEq, Ord, Debug)]
struct AddressIndex(H160, H256);

#[derive(Clone, Debug, Default, Eq, PartialEq)]
pub struct Affected {
    pub nonce: bool,
    pub code: bool,
    pub storage: BTreeSet<H256>,
    pub balance: bool,
}

impl Affected {
    pub fn balance() -> Affected {
        Affected {
            balance: true,
            ..Affected::default()
        }
    }
}

fn general_diff(
    map: &mut BTreeMap<H160, Affected>,
    apply: impl Fn(&mut Affected),
    address: H160,
) {
    let elt = map.get_mut(&address);
    match elt {
        Some(difference) => apply(difference),
        None => {
            let mut base = Affected::default();
            apply(&mut base);
            map.insert(address, base);
        }
    }
}
pub trait Diff {
    fn mark_code(&mut self, address: H160);

    fn mark_balance(&mut self, address: H160);

    fn mark_nonce(&mut self, address: H160);

    fn mark_storage(&mut self, address: H160, index: H256);

    fn union(&mut self, diff: Self);

    fn all_diff(&self) -> Iter<H160, Affected>;
}

impl Diff for BTreeMap<H160, Affected> {
    fn mark_code(&mut self, address: H160) {
        general_diff(self, |diff| diff.code = true, address)
    }

    fn mark_balance(&mut self, address: H160) {
        general_diff(self, |diff| diff.balance = true, address)
    }

    fn mark_nonce(&mut self, address: H160) {
        general_diff(self, |diff| diff.nonce = true, address)
    }

    fn mark_storage(&mut self, address: H160, index: H256) {
        general_diff(
            self,
            |diff| {
                diff.storage.insert(index);
            },
            address,
        )
    }

    fn all_diff(&self) -> Iter<H160, Affected> {
        self.iter()
    }

    fn union(&mut self, diff: Self) {
        fn union_affected(t1: &Affected, t2: &Affected) -> Affected {
            let mut new_set = BTreeSet::new();
            for slot in t1.storage.union(&t2.storage) {
                new_set.insert(*slot);
            }
            Affected {
                nonce: t1.nonce || t2.nonce,
                balance: t1.balance || t2.balance,
                code: t1.code || t2.code,
                storage: new_set,
            }
        }

        for (address, affected1) in diff {
            let affected = match self.get(&address) {
                Some(affected2) => union_affected(&affected1, affected2),
                None => affected1,
            };
            self.insert(address, affected);
        }
    }
}

// TODO: Implement caching for accessed storage value
// issue: https://gitlab.com/tezos/tezos/-/issues/6879

#[derive(Clone, Debug, Default)]
pub struct AccessRecord<Map: Diff> {
    accessed_storage_keys: BTreeSet<AddressIndex>,
    accessed_addresses: BTreeSet<H160>,
    diff: Map,
}

impl AccessRecord<BTreeMap<H160, Affected>> {
    pub fn insert_storage(&mut self, address: H160, index: H256) {
        self.accessed_storage_keys
            .insert(AddressIndex(address, index));
    }

    pub fn contains_storage(&self, address: H160, index: H256) -> bool {
        self.accessed_storage_keys
            .contains(&AddressIndex(address, index))
    }

    pub fn insert_address(&mut self, address: H160) {
        self.accessed_addresses.insert(address);
    }

    pub fn contains_address(&self, address: H160) -> bool {
        self.accessed_addresses.contains(&address)
    }

    pub fn mark_code(&mut self, address: H160) {
        self.diff.mark_code(address)
    }

    pub fn mark_balance(&mut self, address: H160) {
        self.diff.mark_balance(address)
    }

    pub fn mark_nonce(&mut self, address: H160) {
        self.diff.mark_nonce(address)
    }

    pub fn mark_storage(&mut self, address: H160, index: H256) {
        self.diff.mark_storage(address, index)
    }

    pub fn get_diff(self) -> BTreeMap<H160, Affected> {
        self.diff
    }
}
