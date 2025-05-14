use std::{
    error::Error,
    io,
    net::{SocketAddr, UdpSocket},
    os::fd::AsRawFd,
    str::FromStr,
    time::*,
};

use igd_next::{self, SearchError, SearchOptions};
use ocaml::{Pointer, Runtime, Value};

#[ocaml::sig]
pub struct Gateway(igd_next::Gateway);

unsafe impl ocaml::ToValue for Gateway {
    fn to_value(&self, rt: &Runtime) -> Value {
        Pointer::alloc(self.0.clone()).to_value(rt)
    }
}

ocaml::custom!(Gateway);

fn parse_addr(addr: &str) -> Result<SocketAddr, isize> {
    SocketAddr::from_str(addr).map_err(
        |e| {
            println!("{:?}", e);
            (-10)
        }, // e.description().to_string()
    )
}

fn parse_timeout(timeout: f64) -> Result<Duration, isize> {
    Duration::try_from_secs_f64(timeout).map_err(
        |_e| -14, // e.description().to_string()
    )
}

#[ocaml::func]
#[ocaml::sig("bind_addr:string option -> broadcast_address: string option -> timeout:float option -> single_search_timeout: float option -> (gateway, int) result")]
pub fn search_gateway(
    bind_addr: Option<&str>,
    broadcast_address: Option<&str>,
    timeout: Option<f64>,
    single_search_timeout: Option<f64>,
) -> Result<Gateway, isize> {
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
        Err(SearchError::IoError(err)) => {
            println!("Io error: {:?}", err);
            match err.kind() {
                io::ErrorKind::WouldBlock => Err(2),
                _ => Err(10),
            }
        }
        Err(err) => {
            println!("Error: {:?}", err);
            Err(25)
        }
    }
}

// #[ocaml::func]
// #[ocaml::sig("bind_addr:string option -> (Unix.file_descr, string) result")]
// pub fn prepare_socket(bind_addr: Option<&str>) -> Result<i32, String> {
//     let default = SearchOptions::default();

//     let bind_addr = match bind_addr {
//         None => default.bind_addr,
//         Some(addr) => parse_addr(addr)?,
//     };

//     let socket = UdpSocket::bind(bind_addr);

//     match socket {
//         Ok(s) => Ok(s.as_raw_fd()),
//         Err(e) => Err(format!("{:?}", e)),
//     }
// }
