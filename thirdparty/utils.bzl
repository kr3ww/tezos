def ocamlfind_library_impl(ctx: AnalysisContext) -> list[Provider]:
    script_file = ctx.actions.declare_output("find-library.sh")
    ctx.actions.write(
        script_file.as_output(),
        cmd_args("ocamlfind", "query", "$1", ">", "$2", delimiter = " "),
        is_executable = True
    )

    info_file = ctx.actions.declare_output("info")
    args = cmd_args(script_file, ctx.attrs.package, info_file.as_output())
    ctx.actions.run(args, category = "ocamlfind")

    lib_dir = ctx.actions.declare_output("lib")
    archive_file = ctx.actions.declare_output("archive.cmxa")
    def find_library(ctx: AnalysisContext, artifacts, outputs):
        dir = artifacts[info_file].read_string().split("\n")[0]

        args = cmd_args("ln", "-s", dir, outputs[lib_dir].as_output())
        ctx.actions.run(args, category = "symlink_lib")

        args = cmd_args("ln", "-s", dir + "/" + ctx.attrs.archive, outputs[archive_file].as_output())
        ctx.actions.run(args, category = "symlink_archive")
    
    ctx.actions.dynamic_output(
        dynamic = [info_file],
        inputs = [info_file],
        outputs = [lib_dir, archive_file],
        f = find_library,
    )
    
    return [
        DefaultInfo(
            default_output = lib_dir,
            sub_targets = {
                "archive": [
                    DefaultInfo(default_output = archive_file),
                ]
            },
        )
    ]

ocamlfind_library = rule(
    impl = ocamlfind_library_impl,
    attrs = {
        "package": attrs.string(),
        "archive": attrs.string(),
    },
)
