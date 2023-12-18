use std::collections::LinkedList;

///
pub struct InboxBuilder {
    levels: LinkedList<LinkedList<Vec<u8>>>,
}

impl InboxBuilder {
    ///
    pub fn new() -> Self {
        Self {
            levels: LinkedList::new(),
        }
    }

    ///
    pub fn next_level(&mut self) -> &mut Self {
        self.levels.push_back(LinkedList::new());
        self
    }

    ///
    pub fn insert(&mut self, data: Vec<u8>) -> &mut Self {
        let level = match self.levels.back_mut() {
            Some(level) => level,
            None => {
                self.levels.push_back(LinkedList::new());
                self.levels.back_mut().unwrap()
            }
        };

        level.push_back(data);

        self
    }

    ///
    pub fn build(self) -> Inbox {
        Inbox {
            current_level: 1,
            next_id: 0,
            levels: self.levels,
        }
    }
}

///
pub struct Inbox {
    current_level: u32,
    next_id: u32,
    levels: LinkedList<LinkedList<Vec<u8>>>,
}

impl Inbox {
    ///
    pub fn next(&mut self) -> Option<(u32, u32, usize)> {
        match self.levels.front_mut() {
            Some(level) => {
                if self.next_id > 0 {
                    level.pop_front();
                }

                match level.front() {
                    Some(data) => {
                        let info = (self.current_level, self.next_id, data.len());
                        self.next_id += 1;
                        Some(info)
                    }

                    None => {
                        self.levels.pop_front();
                        self.current_level += 1;
                        self.next_id = 0;
                        self.next()
                    }
                }
            }

            None => None,
        }
    }

    ///
    pub fn byte(&self, index: usize) -> Option<u8> {
        let data = self.levels.front()?.front()?;
        let byte = data.get(index)?;
        Some(*byte)
    }
}
