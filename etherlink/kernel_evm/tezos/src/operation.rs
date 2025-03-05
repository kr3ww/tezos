// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>
//
// SPDX-License-Identifier: MIT

pub enum OperationStatus {
    Succeed,
    Failed,
}

pub struct Operation {
    pub status: OperationStatus,
}
