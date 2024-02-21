// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use crate::machine_state::bus::{self, main_memory::MainMemoryLayout, Address};
use std::{borrow::Cow, cmp, collections::BTreeMap, marker::PhantomData};

/// RISC-V program
pub struct Program<'a, ML> {
    _pd: PhantomData<ML>,

    /// Address of the program's entrypoint
    pub entrypoint: Address,

    /// Segments to be written to the main memory
    // Note: `[u8]` owned is `Vec<u8>`. The segment is either re-using an
    // existing slice (e.g. from an open ELF file), or a vector in case the
    // bytes were dynamically created (e.g. chunks for zero-ed memory).
    pub segments: BTreeMap<Address, Cow<'a, [u8]>>,
}

impl<'a, ML> kernel_loader::Memory for Program<'a, ML> {
    fn write_bytes(
        &mut self,
        mut paddr: u64,
        mut bytes: &[u8],
    ) -> Result<(), kernel_loader::Error> {
        if bytes.is_empty() {
            return Ok(());
        }

        // If there is a chunk before [paddr] then we need to check if that
        // chunk potentially overlaps with the location we want to write.
        if let Some((&prev_paddr, prev_bytes)) = self.segments.range_mut(..paddr).last() {
            if (paddr as usize) < (prev_paddr as usize) + prev_bytes.len() {
                // The if-block body applies to this scenario:
                //
                // prev_addr
                // ˇ
                // xxxxxxxxxxxxxxxxx <- prev_bytes
                //          yyyyyyyy <- written to previous chunk
                //          yyyyyyyyzzzzzzzzz <- bytes
                //                  zzzzzzzzz <- new bytes
                //          ^       ^
                //          paddr   new paddr
                //
                // We write yyyyyyyy to the previous chunk, and then update
                // `paddr` and `bytes` to refer to the remaining data.

                // Mutable handle to the previous chunk
                let prev_bytes = prev_bytes.to_mut();

                // Offset into the previous chunk
                let offset = (paddr - prev_paddr) as usize;

                // Offset after the last byte to be written
                let offset_after = cmp::min(offset + bytes.len(), prev_bytes.len());

                // Copy from the new chunk to the previous chunk
                let len_written = offset_after - offset;
                prev_bytes[offset..offset_after].copy_from_slice(&bytes[..len_written]);

                // Update `paddr` and `bytes` so we can continue correctly
                paddr = prev_paddr + offset_after as u64;
                bytes = &bytes[len_written..];
            }
        }

        if bytes.is_empty() {
            return Ok(());
        }

        // If there is a chunk after [paddr] then we need to check if that
        // chunk potentially overlaps with the location we want to write.
        let paddr_after = paddr + bytes.len() as u64;
        if let Some((&addr, data)) = self.segments.range_mut(paddr..paddr_after).next() {
            let bytes_offset = (addr - paddr) as usize;
            let to_write = std::cmp::min(bytes.len(), data.len() - bytes_offset);

            // Write the chunk that overlaps.
            data.to_mut().as_mut_slice()[..to_write]
                .copy_from_slice(&bytes[bytes_offset..bytes_offset + to_write]);

            // Write the chunk before.
            self.segments
                .insert(paddr, Cow::Owned(bytes[..bytes_offset].to_owned()));

            // Write the chunk after.
            let leftover_offset = bytes_offset + to_write;
            return self.write_bytes(paddr + leftover_offset as u64, &bytes[leftover_offset..]);
        }

        self.segments.insert(paddr, Cow::Owned(bytes.to_owned()));

        Ok(())
    }
}

impl<'a, ML: MainMemoryLayout> Program<'a, ML> {
    /// Parse the given ELF executable and convert it into our program
    /// representation. The main memory layout `ML` is used to compute the
    /// correct addresses
    pub fn from_elf(elf: &'a [u8]) -> Result<Self, kernel_loader::Error> {
        let start_if_reloc = bus::start_of_main_memory::<ML>();

        let mut myself = Self {
            _pd: PhantomData,
            entrypoint: start_if_reloc,
            segments: BTreeMap::new(),
        };

        myself.entrypoint = kernel_loader::load_elf(&mut myself, start_if_reloc, elf)?.entry;

        Ok(myself)
    }
}

#[cfg(test)]
mod tests {
    use crate::{
        machine_state::bus::{main_memory::M1G, start_of_main_memory},
        program::Program,
    };
    use std::{fs, io::Cursor};

    #[test]
    fn test_program_from_elf() {
        const PATH: &str = "../../../risc-v-dummy.elf";
        let contents = fs::read(PATH).unwrap();

        let mut buffer = Cursor::new(Vec::new());
        kernel_loader::load_elf(&mut buffer, start_of_main_memory::<M1G>(), &contents).unwrap();
        let buffer = buffer.into_inner();

        let program = Program::<M1G>::from_elf(&contents).unwrap();
        for (addr, segment) in program.segments {
            let addr = addr as usize;
            assert_eq!(&buffer[addr..addr + segment.len()], segment.as_ref());
        }
    }
}
