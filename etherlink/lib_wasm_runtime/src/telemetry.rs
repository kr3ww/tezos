// SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>

use crate::{
    bindings::{self, BindingsError},
    types::OpenTelemetryScope,
};

#[derive(Clone)]
pub enum Scope {
    Root(OpenTelemetryScope),
    Nested(OpenTelemetryScope, Box<Scope>)
}

impl Scope {
    pub fn current(&self) -> &OpenTelemetryScope {
        match self {
            Scope::Root(s) | Scope::Nested(s, _) => &s
        }
    }

    pub fn root(oscope: OpenTelemetryScope) -> Scope {
        Scope::Root(oscope)
    }

    pub fn start(&self, span_name: &str) -> Result<Scope, BindingsError> {
        let oscope = self.current();
        let oscope = bindings::open_span(oscope, span_name)?;
        Ok(Scope::Nested(oscope, Box::new(self.clone())))
    }

    pub fn close(&self) -> Result<Scope, BindingsError> {
        match self {
            Scope::Root(_) => {
                // Don't close root scope, it's opened outside runtime
                Ok(self.clone())
            },
            Scope::Nested(s, scope) => {
                bindings::close_span(&s)?;
                Ok(*scope.clone())
            },
        }
    }

    pub fn close_all(self) -> Result<(), BindingsError> {
        match self {
            Scope::Root(_) => {
                // Don't close root scope, it's opened outside runtime
                Ok(())
            },
            Scope::Nested(s, scope) => {
                bindings::close_span(&s)?;
                (*scope).close_all()
            },
        }
    }
}
