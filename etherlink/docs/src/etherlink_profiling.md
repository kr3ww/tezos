# Profiling `octez-evm-node` with OpenTelemetry and Zipkin

This guide shows how to profile the `octez-evm-node` using OpenTelemetry and visualize the traces in Zipkin.

## 1. Start Zipkin

Run the Zipkin server locally using Docker:

```bash
docker run -d -p 9411:9411 openzipkin/zipkin
```

This exposes the Zipkin UI at http://localhost:9411

---

## 2. Start the EVM Node with Profiling Enabled

Launch `octez-evm-node` with the desired kernel and data directory, e.g.:

```bash
./octez-evm-node run sandbox \
  --kernel evm_kernel.wasm \
  --data-dir local_test \
  --fund 0x6ce4d79d4E77402e1ef3417Fdda433aA744C6e1c
```

---

## 3. Install `otelcol`

You can find instructions [here](https://opentelemetry.io/docs/collector/installation/#linux).

## 4. Create `otel-collector-config.yaml`

Create a config file for the OpenTelemetry Collector with the following content:

```yaml
receivers:
  otlp:
    protocols:
      http:
      grpc:

exporters:
  debug:
    verbosity: detailed
  zipkin:
    endpoint: "http://localhost:9411/api/v2/spans"

service:
  pipelines:
    traces:
      receivers: [otlp]
      exporters: [debug, zipkin]
```

This sets up the collector to receive trace data over OTLP and export it to Zipkin (and also to stdout via `debug`).

---

## 5. Start the OpenTelemetry Collector

Run the collector with the config you just created:

```bash
otelcol --config otel-collector-config.yaml
```

This should start the collector on ports 4317 (gRPC) and 4318 (HTTP) by default.

---

## 5. View Traces in Zipkin

1. Open your browser and go to `http://localhost:9411`.
2. In the **"Service Name"** dropdown, select `octez-evm-node` and execute the request.

---

## Tips

- Use the `debug` exporter to verify traces are reaching the collector.
- Expand time frame in Zipkin.
