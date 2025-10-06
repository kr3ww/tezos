// SPDX-FileCopyrightText: 2025 Nomadic Labs <contact@nomadic-labs.com>
// SPDX-FileCopyrightText: 2025 Functori <contact@functori.com>

use crate::{
    bindings::{self, emit_kernel_span, BindingsError},
    types::OpenTelemetryScope,
};

use chrono::{DateTime, Utc};
use core::fmt;
use opentelemetry::global::{self, set_tracer_provider};
use opentelemetry::{trace::TracerProvider, SpanId};
use opentelemetry_sdk::{
    error::{OTelSdkError, OTelSdkResult},
    trace::{SdkTracer, SdkTracerProvider, SpanData, SpanExporter, Tracer, TracerProviderBuilder},
    Resource,
};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Once, ONCE_INIT};
use tezos_smart_rollup_host::runtime::Runtime;
use tracing::subscriber::set_global_default;
use tracing_opentelemetry::layer;
use tracing_subscriber::prelude::__tracing_subscriber_SubscriberExt;
use tracing_subscriber::Registry;

#[derive(Clone)]
pub struct Scope {
    root: OpenTelemetryScope,
    scopes: Vec<OpenTelemetryScope>,
}

impl Scope {
    pub fn new(root: OpenTelemetryScope) -> Self {
        Self {
            root,
            scopes: vec![],
        }
    }

    pub fn current(&self) -> &OpenTelemetryScope {
        match self.scopes.last() {
            None => &self.root,
            Some(scope) => scope,
        }
    }

    pub fn start(&mut self, span_name: &str) -> Result<(), BindingsError> {
        let oscope = bindings::open_span(self.current(), span_name)?;
        self.scopes.push(oscope);
        Ok(())
    }

    pub fn close(&mut self) -> Result<(), BindingsError> {
        if let Some(oscope) = self.scopes.pop() {
            bindings::close_span(&oscope)?;
        }
        Ok(())
    }

    pub fn close_all(&mut self) -> Result<(), BindingsError> {
        while self.scopes.len() > 0 {
            self.close()?;
        }
        Ok(())
    }
}

pub struct KernelSpanExporter {
    resource: Resource,
    is_shutdown: AtomicBool,
    resource_emitted: AtomicBool,
}

impl KernelSpanExporter {
    pub fn new() -> Self {
        Self {
            resource: Resource::builder().build(),
            is_shutdown: AtomicBool::new(false),
            resource_emitted: AtomicBool::new(false),
        }
    }
}

impl fmt::Debug for KernelSpanExporter {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("KernelSpanExporter")
    }
}

impl SpanExporter for KernelSpanExporter {
    async fn export(&self, batch: Vec<SpanData>) -> OTelSdkResult {
        if self.is_shutdown.load(Ordering::SeqCst) {
            Err(OTelSdkError::AlreadyShutdown)
        } else {
            let mut s = String::new();

            s = s + "Spans\n";
            if self
                .resource_emitted
                .compare_exchange(false, true, Ordering::SeqCst, Ordering::SeqCst)
                .is_err()
            {
                s = s + &format_spans(batch);
                emit_kernel_span(&s);
            } else {
                s = s + "Resource\n";
                if let Some(schema_url) = self.resource.schema_url() {
                    s = s + &format!("\tResource SchemaUrl: {schema_url:?}\n");
                }

                self.resource.iter().for_each(|(k, v)| {
                    s = s.clone() + &format!("\t ->  {k}={v:?}\n");
                });

                s = s + &format_spans(batch);
                emit_kernel_span(&s);
            }

            Ok(())
        }
    }

    fn shutdown(&mut self) -> OTelSdkResult {
        self.is_shutdown.store(true, Ordering::SeqCst);
        Ok(())
    }

    fn set_resource(&mut self, res: &opentelemetry_sdk::Resource) {
        self.resource = res.clone();
    }
}

fn format_spans(batch: Vec<SpanData>) -> String {
    let mut s = String::new();

    for (i, span) in batch.into_iter().enumerate() {
        s = s + &format!("Span #{i}\n");
        s = s + "\tInstrumentation Scope\n";
        s = s + &format!(
            "\t\tName         : {:?}\n",
            &span.instrumentation_scope.name()
        );
        if let Some(version) = &span.instrumentation_scope.version() {
            s = s + &format!("\t\tVersion  : {version:?}\n");
        }
        if let Some(schema_url) = &span.instrumentation_scope.schema_url() {
            s = s + &format!("\t\tSchemaUrl: {schema_url:?}\n");
        }
        span.instrumentation_scope
            .attributes()
            .enumerate()
            .for_each(|(index, kv)| {
                if index == 0 {
                    s = s.clone() + "\t\tScope Attributes:\n";
                }
                s = s.clone() + &format!("\t\t\t ->  {}: {}\n", kv.key, kv.value);
            });

        s = s + "\n";
        s = s + &format!("\tName         : {}\n", &span.name);
        s = s + &format!("\tTraceId      : {}\n", &span.span_context.trace_id());
        s = s + &format!("\tSpanId       : {}\n", &span.span_context.span_id());
        s = s + &format!("\tTraceFlags   : {:?}\n", &span.span_context.trace_flags());
        if span.parent_span_id == SpanId::INVALID {
            s = s + &format!("\tParentSpanId : None (root span)\n");
        } else {
            s = s + &format!("\tParentSpanId : {}\n", &span.parent_span_id);
        }
        s = s + &format!("\tKind         : {:?}\n", &span.span_kind);

        let datetime: DateTime<Utc> = span.start_time.into();
        s = s + &format!(
            "\tStart time   : {}\n",
            datetime.format("%Y-%m-%d %H:%M:%S%.6f")
        );
        let datetime: DateTime<Utc> = span.end_time.into();
        s = s + &format!(
            "\tEnd time     : {}\n",
            datetime.format("%Y-%m-%d %H:%M:%S%.6f")
        );
        s = s + &format!("\tStatus       : {:?}\n", &span.status);

        let mut print_header = true;
        for kv in span.attributes.iter() {
            if print_header {
                s = s + "\tAttributes:\n";
                print_header = false;
            }
            s = s + &format!("\t\t ->  {}: {}\n", kv.key, kv.value);
        }

        span.events.iter().enumerate().for_each(|(index, event)| {
            if index == 0 {
                s = s.clone() + "\tEvents:\n";
            }
            s = s.clone() + &format!("\tEvent #{index}\n");
            s = s.clone() + &format!("\tName      : {}\n", event.name);
            let datetime: DateTime<Utc> = event.timestamp.into();
            s = s.clone()
                + &format!(
                    "\tTimestamp : {}\n",
                    datetime.format("%Y-%m-%d %H:%M:%S%.6f")
                );

            event.attributes.iter().enumerate().for_each(|(index, kv)| {
                if index == 0 {
                    s = s.clone() + "\tAttributes:\n";
                }
                s = s.clone() + &format!("\t\t ->  {}: {}\n", kv.key, kv.value);
            });
        });

        span.links.iter().enumerate().for_each(|(index, link)| {
            if index == 0 {
                s = s.clone() + "\tLinks:\n";
            }
            s = s.clone() + &format!("\tLink #{index}\n");
            s = s.clone() + &format!("\tTraceId: {}\n", link.span_context.trace_id());
            s = s.clone() + &format!("\tSpanId : {}\n", link.span_context.span_id());

            link.attributes.iter().enumerate().for_each(|(index, kv)| {
                if index == 0 {
                    s = s.clone() + "\tAttributes:\n";
                }
                s = s.clone() + &format!("\t\t ->  {}: {}\n", kv.key, kv.value);
            });
        });
    }

    s
}

static INIT_GLOBAL_TRACER: Once = Once::new();

pub fn init_global_tracer() {
    INIT_GLOBAL_TRACER.call_once(|| {
        let provider = SdkTracerProvider::builder()
            .with_simple_exporter(KernelSpanExporter::new())
            .build();

        let tracer = provider.tracer("kernel-runtime-tracer");

        let telemetry = layer().with_tracer(tracer);

        let subscriber = Registry::default()
            .with(telemetry)
            .with(tracing_subscriber::filter::LevelFilter::TRACE);

        set_global_default(subscriber).unwrap();
    });
}
