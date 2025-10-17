use proc_macro::TokenStream;
use quote::quote;
use syn::{
    parse::Parser, punctuated::Punctuated, Expr, FnArg, ItemFn, Lit, Meta, Pat,
};

#[proc_macro_attribute]
pub fn tracing(attr: TokenStream, item: TokenStream) -> TokenStream {
    #[cfg(not(feature = "tracing"))]
    return item;

    #[cfg(feature = "tracing")]
    {
        let args = Punctuated::<Meta, syn::Token![,]>::parse_terminated
            .parse(attr)
            .expect("Failed to parse attributes");
        let function: ItemFn = syn::parse(item).expect("Failed to parse function");

        let mut host_expr = None;
        let mut trace_name = None;

        for arg in args {
            if let Meta::NameValue(nv) = arg {
                if nv.path.is_ident("host") {
                    if let Expr::Lit(syn::ExprLit { lit: Lit::Str(lit), .. }) = nv.value {
                        let parsed_expr: syn::Expr = syn::parse_str(&lit.value())
                            .expect("Failed to parse host expression");
                        host_expr = Some(quote!(#parsed_expr));
                    }
                } else if nv.path.is_ident("name") {
                    if let Expr::Lit(syn::ExprLit { lit: Lit::Str(lit), .. }) = nv.value {
                        trace_name = Some(lit.value());
                    }
                }
            }
        }

        let fn_name = function.sig.ident.to_string();
        let final_trace_name = trace_name.unwrap_or(fn_name);

        let final_host_expr = if let Some(expr) = host_expr {
            expr
        } else if let Some(first_arg) = function.sig.inputs.first() {
            if let FnArg::Typed(pat_type) = first_arg {
                if let Pat::Ident(pat_ident) = &*pat_type.pat {
                    let ident = &pat_ident.ident;
                    quote!(#ident)
                } else {
                    panic!("The first argument must be a simple identifier if `host` is not provided.");
                }
            } else {
                panic!("Function must have at least one typed argument if `host` is not provided.");
            }
        } else {
            panic!("Function must have at least one argument if `host` is not provided.");
        };

        let block = function.block;
        let new_body = quote! {
            {
                tezos_evm_logging::with_tracing(#final_host_expr, #final_trace_name, |#final_host_expr| #block)
            }
        };

        let ItemFn { attrs, vis, sig, .. } = function;

        let mut new_attrs = attrs.clone();
        new_attrs.retain(|a| !a.path().is_ident("tracing"));

        quote! {
            #(#new_attrs)*
            #vis #sig #new_body
        }.into()
    }
}
