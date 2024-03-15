def my_rule_impl(ctx: AnalysisContext):
    exe_out = ctx.actions.declare_output("target/release", "risc-v-sandbox")

    cmd = cmd_args([
        "cargo",
        "build",
        "--release",
        "--target-dir",
        cmd_args(exe_out.as_output()).parent(2),
        "--manifest-path",
        cmd_args(ctx.attrs.root, format = "{}/Cargo.toml"),
        "--package", "risc-v-sandbox",
        
    ])
    ctx.actions.run(cmd, category = "cargo")

    run_cmd = cmd_args(exe_out)

    return [DefaultInfo(default_output = exe_out), RunInfo(run_cmd)]
    
my_rule = rule(impl = my_rule_impl, attrs = {
    "root": attrs.source(allow_directory = True)
})
