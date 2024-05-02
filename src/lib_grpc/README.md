# Lib_grpc, a simple library for calling grpc services over Http2 from ocaml

This library builds upon the libraries `grpc`, `h2_lwt` and `h2_lwt_unix` to
perform client calls over grpc services. At the present time, it supports calling
the following kind of grpc services:
* Single request, Single response
* Single request, Streamed response.

The workflow to enable calling a grpc service from ocaml can be summarised in the
following three steps:
* Define an ocaml library that automatically generates the encodings and decodings
  from the protobuf data structures and services defined in a .proto file. To this purpose,
  the manifest provides a function `Manifest.protobuf_rule` that can be specified in
  the `~dune` argument of the library definition. The specific syntax is
  ```
  ~dune:Dune.[protobuf_rule proto_filename1_without_suffix; protobuf_rule proto_filename2_without_suffix; ...]
  ```
* Leverage the `lib_grpc` library to create the services from the files generated in
  the step above, using the `Tezos_grpc.Client.Rpc.make` function,
* Create a client connected to a remote server via http2, using the funtion
  `Tezos_grpc.Client.make`,
* Call single request/single response services using `Tezos_grpc.Client.call`, and
  single request/streamed response services using `Tezos_grpc.Client.streamed_call`.


 # Tutorial: Interacting with a grpc echo service written in rust.

For this tutorial, we will show how to implement a simple client binary
that interacts with a simple echo server written in Rust using Tonic.
The code for the server is available as the [streaming example in the tonic repository.](https://github.com/hyperium/tonic/tree/068421a0bdd966eada1cc2aab70fa0845a4bb87a/examples/src/streaming)
It uses the protobuf definitions from the file
 [echo.proto](https://github.com/hyperium/tonic/blob/068421a0bdd966eada1cc2aab70fa0845a4bb87a/examples/proto/echo/echo.proto),
 which are pasted here for completeness.

```
/*
 *
 * Copyright 2018 gRPC authors.
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *     http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 *
 */

 syntax = "proto3";

 package grpc.examples.echo;

 // EchoRequest is the request for echo.
 message EchoRequest {
   string message = 1;
 }

 // EchoResponse is the response for echo.
 message EchoResponse {
   string message = 1;
 }

 // Echo is the echo service.
 service Echo {
   // UnaryEcho is unary echo.
   rpc UnaryEcho(EchoRequest) returns (EchoResponse) {}
   // ServerStreamingEcho is server side streaming.
   rpc ServerStreamingEcho(EchoRequest) returns (stream EchoResponse) {}
   // ClientStreamingEcho is client side streaming.
   rpc ClientStreamingEcho(stream EchoRequest) returns (EchoResponse) {}
   // BidirectionalStreamingEcho is bidi streaming.
   rpc BidirectionalStreamingEcho(stream EchoRequest) returns (stream EchoResponse) {}
 }
```

Because our grpc client implementation only supports single request/single response  and
single request/streamed response calls, we will only focus on the `UnaryEcho` and
`ServerStreamingEcho` rpc services from the definition above.

## Running the server

As a first step, let's clone the tonic repository and run the streaming server.
In a directory of your choice, run

```
git clone https://github.com/hyperium/tonic.git
```

you can execute build the examples with the following commands

```
cd examples
cargo build
```

then you can run the server from the same directory by yping
