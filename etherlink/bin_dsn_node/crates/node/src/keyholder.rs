use std::{
    collections::{HashSet, VecDeque},
    fs::{self, File},
    io::{Read, Write},
    time::{Duration, SystemTime},
};

const STORAGE_PATH: &str = "./stop_list_storage";

#[derive(Clone, Debug, clap::Args)]
pub struct Args {}

#[allow(unused)]
struct StopList {
    record: VecDeque<Vec<u8>>,
    record_set: HashSet<Vec<u8>>,
    max_size: usize,
    last_update: SystemTime,
    backup_interval: Duration,
}

#[allow(unused)]
impl StopList {
    fn new(max_size: usize, backup_interval: u64) -> Self {
        let mut stoplist = StopList {
            record: VecDeque::with_capacity(max_size),
            record_set: HashSet::with_capacity(max_size),
            max_size,
            last_update: SystemTime::now(),
            backup_interval: Duration::from_secs(backup_interval),
        };
        stoplist.read_from_disk();
        stoplist
    }

    fn is_in_stop_list(&mut self, tx: &Vec<u8>) -> bool {
        if SystemTime::now()
            .duration_since(self.last_update)
            .unwrap_or_default()
            > self.backup_interval
        {
            self.store_to_disk();
            self.last_update = SystemTime::now();
        }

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

    pub fn store_to_disk(&self) -> std::io::Result<()> {
        let json_string = serde_json::to_string(&self.record)?;
        let mut file = File::create(STORAGE_PATH)?;
        file.write_all(json_string.as_bytes())?;
        Ok(())
    }

    fn read_from_disk(&mut self) -> std::io::Result<()> {
        let mut file = File::open(STORAGE_PATH)?;
        let mut json_string = String::new();
        file.read_to_string(&mut json_string)?;
        let record: VecDeque<Vec<u8>> = serde_json::from_str(&json_string)?;
        self.record = record;
        self.record_set = self.record.iter().cloned().collect();
        Ok(())
    }

    pub fn clear_storage() -> std::io::Result<()> {
        fs::remove_file(STORAGE_PATH)?;
        Ok(())
    }
}

pub async fn run(_args: Args) {}

#[cfg(test)]
mod tests {
    use std::{thread, time::Duration};

    use super::StopList;

    #[test]
    fn test_stop_list() {
        let mut stop_list = StopList::new(5, u64::MAX);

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

        let _ = StopList::clear_storage();
    }

    #[test]
    fn test_stop_list_storage_backup() {
        let mut stop_list = StopList::new(5, 1);

        let tx1 = vec![1];

        assert!(!stop_list.is_in_stop_list(&tx1));
        thread::sleep(Duration::from_millis(2000));
        assert!(stop_list.is_in_stop_list(&tx1));

        let mut stop_list2 = StopList::new(5, 1);

        assert!(stop_list2.is_in_stop_list(&tx1));

        let _ = StopList::clear_storage();
    }
}
