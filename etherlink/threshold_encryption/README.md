# Threshold encryption

This crate contains high-level crypto primitives as well as common structures for integrating threshold encryption into Etherlink.  
It is aimed to be used by Etherlink kernel, DSN node (sidecar), and other tooling.

## Summary

BZTE adapted for arbirary sized payloads (transactions) and protected from replay attacks.
Compatible with DKG producing public keys in G1 of BLS12-381.
Suitable for small committee size.
Contains several optimizations for minimizing spam attack surface.

## About

The crate reuses most of the functionality from the [`blsttc`](https://github.com/maidsafe/blsttc) crate by MaidSafe.  
It is also inspired by [Ferveo](https://github.com/anoma/ferveo), especially batch optimizations.  

Check out the full scheme description: https://hackmd.io/@m-kus/rJXTo9_pT
