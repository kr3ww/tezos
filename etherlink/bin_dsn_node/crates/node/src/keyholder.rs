use std::collections::{HashSet, VecDeque};

#[derive(Clone, Debug, clap::Args)]
pub struct Args {}

#[allow(unused)]
struct StopList {
    record: VecDeque<Vec<u8>>,
    record_set: HashSet<Vec<u8>>,
    max_size: usize,
}

#[allow(unused)]
impl StopList {
    fn new(max_size: usize) -> Self {
        StopList {
            record: VecDeque::with_capacity(max_size),
            record_set: HashSet::with_capacity(max_size),
            max_size,
        }
    }

    fn is_in_stop_list(&mut self, tx: &Vec<u8>) -> bool {
        let result = self.record_set.contains(tx);
        if !result {
            if self.record.len() == self.max_size {
                if let Some(evicted) = self.record.pop_front() {
                    self.record_set.remove(&evicted);
                }
            }
            self.record.push_back(tx.clone());
            self.record_set.insert(tx.to_vec());
        }
        result
    }
}

pub async fn run(_args: Args) {}

#[cfg(test)]
mod tests {
    use super::StopList;

    #[test]
    fn test_stop_list() {
        let mut stop_list = StopList::new(5);

        let tx1 = vec![1];
        let tx2 = vec![1, 2];
        let tx3 = vec![1, 2, 3];
        let tx4 = vec![1, 2, 3, 4];
        let tx5 = vec![1, 2, 3, 4, 5];
        let tx6 = vec![1, 2, 3, 4, 5, 6];
        assert!(!stop_list.is_in_stop_list(&tx1));
        assert!(stop_list.is_in_stop_list(&tx1));

        assert!(!stop_list.is_in_stop_list(&tx2));
        assert!(stop_list.is_in_stop_list(&tx2));

        assert!(!stop_list.is_in_stop_list(&tx3));
        assert!(stop_list.is_in_stop_list(&tx3));

        assert!(!stop_list.is_in_stop_list(&tx4));
        assert!(stop_list.is_in_stop_list(&tx4));

        assert!(!stop_list.is_in_stop_list(&tx5));
        assert!(stop_list.is_in_stop_list(&tx5));

        assert!(!stop_list.is_in_stop_list(&tx6));
        assert!(stop_list.is_in_stop_list(&tx6));

        assert!(!stop_list.is_in_stop_list(&tx1));
    }
}
