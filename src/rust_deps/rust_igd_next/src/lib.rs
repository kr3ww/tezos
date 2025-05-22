// SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>
//
// SPDX-License-Identifier: MIT

use std::{error::Error, net::SocketAddr, str::FromStr, time::*};

use igd_next::{self, PortMappingProtocol, SearchError, SearchOptions};
use ocaml::{Pointer, Runtime, Value};

#[ocaml::sig]
pub struct Gateway(igd_next::Gateway);

ocaml::custom!(Gateway);

unsafe impl ocaml::ToValue for Gateway {
    fn to_value(&self, rt: &Runtime) -> Value {
        Pointer::alloc(self.0.clone()).to_value(rt)
    }
}

unsafe impl ocaml::FromValue for Gateway {
    fn from_value(v: Value) -> Self {
        unsafe {
            let ptr: *const igd_next::Gateway = v.abstract_ptr_val();
            Gateway((*ptr).clone())
        }
    }
}

// TODO: classify the errors
fn parse_addr(addr: &str) -> Result<SocketAddr, String> {
    SocketAddr::from_str(addr).map_err(|e| format!("{:?}", e))
}

fn parse_timeout(timeout: f64) -> Result<Duration, String> {
    Duration::try_from_secs_f64(timeout).map_err(|e| format!("{:?}", e))
}

#[ocaml::func]
#[ocaml::sig(
    "bind_addr:string option -> broadcast_address: string option -> timeout:float option -> single_search_timeout: float option -> (gateway, string) result"
)]
pub fn search_gateway(
    bind_addr: Option<&str>,
    broadcast_address: Option<&str>,
    timeout: Option<f64>,
    single_search_timeout: Option<f64>,
) -> Result<Gateway, String> {
    let default = SearchOptions::default();

    let bind_addr = match bind_addr {
        None => default.bind_addr,
        Some(addr) => parse_addr(addr)?,
    };

    let broadcast_address = match broadcast_address {
        None => default.broadcast_address,
        Some(addr) => parse_addr(addr)?,
    };

    let timeout = match timeout {
        None => default.timeout,
        Some(timeout) => Some(parse_timeout(timeout)?),
    };

    let single_search_timeout = match single_search_timeout {
        None => default.single_search_timeout,
        Some(timeout) => Some(parse_timeout(timeout)?),
    };

    let options = SearchOptions {
        bind_addr,
        broadcast_address,
        timeout,
        single_search_timeout,
    };

    match igd_next::search_gateway(options) {
        Ok(g) => Ok(Gateway(g)),
        Err(err) => Err(format!("{:?}", err)),
    }
}

#[ocaml::sig("Tcp | Udp")]
#[derive(ocaml::FromValue, ocaml::ToValue)]
pub enum Protocol {
    Tcp,
    Udp,
}

impl From<Protocol> for PortMappingProtocol {
    fn from(p: Protocol) -> Self {
        match p {
            Protocol::Tcp => PortMappingProtocol::TCP,
            Protocol::Udp => PortMappingProtocol::UDP,
        }
    }
}

#[ocaml::func]
#[ocaml::sig(
    "gateway -> protocol -> local_addr:string -> local_port:int -> external_port:int -> lease_duration:int32 -> description:string -> (unit, string) result"
)]
pub fn gateway_map_port(
    gateway: &Gateway,
    protocol: Protocol,
    local_addr: &str,
    local_port: u16,
    external_port: u16,
    lease_duration: u32,
    description: &str,
) -> Result<(), String> {
    let local_addr = parse_addr(&format!("{local_addr}:{local_port}"))?;
    gateway
        .0
        .add_port(
            protocol.into(),
            external_port,
            local_addr,
            lease_duration,
            description,
        )
        .map_err(|e| format!("{e:?}"))
}

#[ocaml::func]
#[ocaml::sig(
    "gateway -> protocol -> local_addr:string -> local_port:int -> lease_duration:int32 -> description:string -> (int, string) result"
)]
pub fn gateway_map_any_port(
    gateway: &Gateway,
    protocol: Protocol,
    local_addr: &str,
    local_port: u16,
    lease_duration: u32,
    description: &str,
) -> Result<u16, String> {
    let local_addr = parse_addr(&format!("{local_addr}:{local_port}"))?;
    gateway
        .0
        .add_any_port(protocol.into(), local_addr, lease_duration, description)
        .map_err(|e| format!("{e:?}"))
}

#[ocaml::func]
#[ocaml::sig("gateway -> string")]
pub fn show_gateway(gateway: &Gateway) -> String {
    format!("{:?}", gateway.0)
}

#[ocaml::func]
#[ocaml::sig("gateway -> string")]
pub fn gateway_ip(gateway: &Gateway) -> String {
    gateway.0.addr.ip().to_string()
}
