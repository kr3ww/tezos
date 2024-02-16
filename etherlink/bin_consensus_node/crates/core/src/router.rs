// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use std::{
    collections::HashMap,
    hash::Hash,
    sync::{Arc, RwLock},
};
use tokio::sync::mpsc::{self, error::TrySendError};

#[derive(Debug, thiserror::Error)]
pub enum RouterError {
    #[error("Failed to acquire write lock")]
    WriteLockAcquireFailure,

    #[error("Failed to acquire read lock")]
    ReadLockAcquireFailure,

    #[error("Route already exists: {0}")]
    RouteAlreadyExists(String),

    #[error("No handlers for route: {0}")]
    NoRouteHandlers(String),

    #[error("Route handler has been dropped: {0}")]
    RouteHandlerDropped(String),

    #[error("Route handler is overwhelmed: {0}")]
    RouteHandlerOverwhelmed(String),
}

#[derive(Debug, Clone)]
pub struct Router<Route: Hash + PartialEq + Eq + ToString, Message: Clone> {
    handlers: Arc<RwLock<HashMap<Route, mpsc::Sender<Message>>>>,
}

impl<T: Hash + PartialEq + Eq + ToString, M: Clone> Router<T, M> {
    pub fn new() -> Self {
        Self {
            handlers: Arc::new(RwLock::new(HashMap::new())),
        }
    }

    pub fn clear(&mut self) -> Result<(), RouterError> {
        self.handlers
            .write()
            .map_err(|_| RouterError::WriteLockAcquireFailure)?
            .clear();
        Ok(())
    }

    pub fn add_handler(
        &mut self,
        route: T,
        queue_size: usize,
    ) -> Result<mpsc::Receiver<M>, RouterError> {
        if self
            .handlers
            .read()
            .map_err(|_| RouterError::ReadLockAcquireFailure)?
            .contains_key(&route)
        {
            return Err(RouterError::RouteAlreadyExists(route.to_string()));
        }

        let (tx, rx) = mpsc::channel(queue_size);
        self.handlers
            .write()
            .map_err(|_| RouterError::WriteLockAcquireFailure)?
            .insert(route, tx);

        Ok(rx)
    }

    pub fn unicast(&self, route: &T, message: M) -> Result<(), RouterError> {
        self.handlers
            .read()
            .map_err(|_| RouterError::ReadLockAcquireFailure)?
            .get(route)
            .ok_or_else(|| RouterError::NoRouteHandlers(route.to_string()))?
            .try_send(message)
            .map_err(|err| match err {
                TrySendError::Closed(_) => RouterError::RouteHandlerDropped(route.to_string()),
                TrySendError::Full(_) => RouterError::RouteHandlerOverwhelmed(route.to_string()),
            })
    }

    pub fn broadcast(&self, message: M) -> Result<usize, RouterError> {
        Ok(self
            .handlers
            .read()
            .map_err(|_| RouterError::ReadLockAcquireFailure)?
            .values()
            .filter_map(|tx| tx.try_send(message.clone()).ok().map(|_| 1))
            .sum())
    }

    pub fn multicast<F: Fn(&T) -> bool>(
        &self,
        predicate: F,
        message: M,
    ) -> Result<usize, RouterError> {
        Ok(self
            .handlers
            .read()
            .map_err(|_| RouterError::ReadLockAcquireFailure)?
            .iter()
            .filter_map(|(route, tx)| {
                if predicate(route) {
                    tx.try_send(message.clone()).ok().map(|_| 1)
                } else {
                    None
                }
            })
            .sum())
    }
}
