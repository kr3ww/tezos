mod env;
mod host_funcs;

use crate::{
    api::Kernel,
    bindings,
    types::{EvmTree, OCamlString, SmartRollupAddress},
};
pub use env::{Env, InputsBuffer};
use ocaml::Error;
use wasmer::{Engine, FromToNativeWasmType, FunctionEnv, Instance, Store, TypedFunction};

pub enum RunStatus {
    Done(EvmTree),
    PendingKernelUpgrade(EvmTree, InputsBuffer),
}

pub struct Runtime {
    store: Store,
    instance: Instance,
    env: FunctionEnv<Env>,
}

impl Runtime {
    pub fn new(
        engine: &Engine,
        kernel: &Kernel,
        tree: &EvmTree,
        rollup_address: SmartRollupAddress,
        inputs_buffer: InputsBuffer,
        preimages_dir: OCamlString,
    ) -> Result<Self, Error> {
        let mut store = Store::new(engine.clone());
        let engine_env = Env::new(tree, rollup_address, inputs_buffer, preimages_dir);
        let env = FunctionEnv::new(&mut store, engine_env);
        let imports = host_funcs::imports(&mut store, &env);
        let instance = Instance::new(&mut store, kernel.as_ref(), &imports)?;
        let memory = instance.exports.get_memory("memory")?.clone();
        env.as_mut(&mut store).set_memory(&memory);

        Ok(Runtime {
            store,
            instance,
            env,
        })
    }

    fn store(&self) -> &Store {
        &self.store
    }

    fn store_mut(&mut self) -> &mut Store {
        &mut self.store
    }

    fn reboot_requested(&mut self) -> Result<bool, Error> {
        let (reboot, evm_tree) = bindings::check_reboot_flag(&self.env.as_ref(&self.store).tree())?;

        self.env.as_mut(&mut self.store).set_tree(evm_tree);

        Ok(reboot)
    }

    fn create_reboot_flag(&mut self) -> Result<(), Error> {
        let evm_tree = self.env.as_ref(&self.store).tree();
        let (evm_tree, _) = bindings::store_write(evm_tree, "/kernel/env/reboot", 0, &[])?;
        self.env.as_mut(&mut self.store).set_tree(evm_tree);

        Ok(())
    }

    fn needs_kernel_reload(&self) -> bool {
        self.env.as_ref(self.store()).needs_request_kernel()
    }

    pub fn run(&mut self, entrypoint: &str) -> Result<RunStatus, Error> {
        let kernel_run = self.instance.exports.get_function(entrypoint)?.clone();

        // If the initial state was computed by the WASM PVM, then the reboot flag is set (because
        // the first “reboot” is used to collect the shared inbox messages to fill the inputs
        // buffer. We don’t need this in our case, but in order to remain compatible, (1) we assume
        // the reboot flag can be set and we remove it, and (2) we will create it once the
        // computation is over.
        let _ = self.reboot_requested()?;

        // We don’t modify the reboot counter, so the kernel will never print the `Kernel
        // Invocation` header. We print it ourselves instead.
        self.env
            .as_ref(&self.store)
            .write_debug("------------------ Kernel Invocation ------------------\n".as_bytes());

        loop {
            let _result = kernel_run.call(self.store_mut(), &[])?;

            if self.needs_kernel_reload() {
                let env = self.env.as_ref(self.store());
                return Ok(RunStatus::PendingKernelUpgrade(
                    env.tree().clone(),
                    env.inputs_buffer().clone(),
                ));
            }

            if !self.reboot_requested()? {
                // We do that to be compatible with the WASM PVM, which creates it in the collect
                // stage.
                self.create_reboot_flag()?;

                let env = self.env.as_ref(self.store());
                return Ok(RunStatus::Done(env.tree().clone()));
            }
        }
    }

    // TODO: This will become useful when we start implementing ad-hoc functions that don’t need to
    // go through the shared inbox to work.
    #[allow(dead_code)]
    pub fn get_typed_function<Args, Ret>(
        &self,
        name: &str,
    ) -> Result<TypedFunction<Args, Ret>, Error>
    where
        Args: FromToNativeWasmType,
        Ret: FromToNativeWasmType,
    {
        let f = self
            .instance
            .exports
            .get_typed_function(&self.store, name)?;

        Ok(f)
    }
}
