Profiler PPX
============

The profiler PPX is an OCaml preprocessing tool allowing to use the ``Profiler``
functions in any part of the code. The PPX allows to choose at compile time if
we want to have the profiler enabled or not.

This guide is aimed at explaining how to use the PPX, not the ``Profiler``. For
explanations about the profiler, please look at this :doc:`page <./profiler_module>`.

*Both the PPX rewriter (our specific instance defined in* :package-api:`the
Ppx_profiler module <octez-libs/Ppx_profiler/index.html>`) *and the PPX, the
mechanism used to preprocess files in OCaml, are called PPX in this document.*

Why a Profiler PPX?
-------------------

After having created a profiler, you can create a wrapper around it in any file
with

.. literalinclude:: ../../src/lib_ppx_profiler/test/test_ppx_profiler.ml
  :language: OCaml
  :start-after: [start:module-declaration]
  :end-before: [end:module-declaration]

That can be used like this

.. literalinclude:: ../../src/lib_ppx_profiler/test/test_ppx_profiler.ml
  :language: OCaml
  :start-after: [start:profile-example-1]
  :end-before: [end:profile-example-1]

The issue with this direct approach is that it creates wrapper around functions
that may hinder their functioning. This is not wanted since the profiler is only
used by devs hence the use of a PPX that is controlled by an environment variable.

.. code-block:: OCaml

   TEZOS_PPX_PROFILER=<value> make

Will preprocess the code before compiling. The ``value`` field is described
:ref:`enabled-drivers`.

This will allow to preprocess

.. literalinclude:: ../../src/lib_ppx_profiler/test/test_ppx_profiler.ml
  :language: OCaml
  :start-after: [start:profile-example-2]
  :end-before: [end:profile-example-2]

into the code showed previously.

It should be noted that a ``Profiler`` module has to be available and has to
have the signature of :package-api:`the Profiler.GLOBAL_PROFILER module
<octez-libs/Tezos_base/Profiler/module-type-GLOBAL_PROFILER/index.html>` that
can be obtained with

.. literalinclude:: ../../src/lib_ppx_profiler/test/test_ppx_profiler.ml
  :language: OCaml
  :start-after: [start:module-declaration]
  :end-before: [end:module-declaration]

Of course you can create any module with this signature but in case you didn't
name it ``Profiler`` (let's say you name it ``My_profiler``) you'll have to
declare your PPX attributes with a ``profiler_module`` field:

.. literalinclude:: ../../src/lib_ppx_profiler/test/test_ppx_profiler.ml
  :language: OCaml
  :start-after: [start:profile-example-3]
  :end-before: [end:profile-example-3]

This will be preprocessed into

.. literalinclude:: ../../src/lib_ppx_profiler/test/test_ppx_profiler.ml
  :language: OCaml
  :start-after: [start:profile-example-4]
  :end-before: [end:profile-example-4]


How to use this PPX?
--------------------

There are three types of functions in the Profiler library.

1. Inline functions
^^^^^^^^^^^^^^^^^^^

These functions are (for details about them, look at the :doc:`./profiler_module`
document)

- ``aggregate : verbosity:verbosity -> string * metadata -> unit``
- ``mark : verbosity:verbosity -> string list * metadata -> unit``
- ``record : verbosity:verbosity -> string * metadata -> unit``
- ``stamp : verbosity:verbosity -> string * metadata -> unit``
- ``stop : unit -> unit``

The PPX allows to replace

.. literalinclude:: ../../src/lib_ppx_profiler/test/test_ppx_profiler.ml
  :language: OCaml
  :start-after: [start:profile-example-5]
  :end-before: [end:profile-example-5]

with

.. literalinclude:: ../../src/lib_ppx_profiler/test/test_ppx_profiler.ml
  :language: OCaml
  :start-after: [start:profile-example-6]
  :end-before: [end:profile-example-6]

You can also decompose it to be sure of the evaluation order:

.. literalinclude:: ../../src/lib_ppx_profiler/test/test_ppx_profiler.ml
  :language: OCaml
  :start-after: [start:profile-example-7]
  :end-before: [end:profile-example-7]

2. Wrapping functions
^^^^^^^^^^^^^^^^^^^^^

These functions are:

- ``aggregate_f : verbosity:verbosity -> string * metadata -> (unit -> 'a) -> 'a``
- ``aggregate_s : verbosity:verbosity -> string * metadata -> (unit -> 'a Lwt.t) -> 'a Lwt.t``
- ``record_f : verbosity:verbosity -> string * metadata -> (unit -> 'a) -> 'a``
- ``record_s : verbosity:verbosity -> string * metadata -> (unit -> 'a Lwt.t) -> 'a Lwt.t``
- ``span_f : verbosity:verbosity -> string list * metadata -> (unit -> 'a) -> 'a``
- ``span_s : verbosity:verbosity -> string list * metadata -> (unit -> 'a Lwt.t) -> 'a Lwt.t``

The PPX allows to replace

.. literalinclude:: ../../src/lib_ppx_profiler/test/test_ppx_profiler.ml
  :language: OCaml
  :start-after: [start:profile-example-8]
  :end-before: [end:profile-example-8]

with

.. literalinclude:: ../../src/lib_ppx_profiler/test/test_ppx_profiler.ml
  :language: OCaml
  :start-after: [start:profile-example-9]
  :end-before: [end:profile-example-9]

3. Custom functions
^^^^^^^^^^^^^^^^^^^^^

You may want to declare a function that should only be used when the PPX is
active. In this case you don't want to compile nor call this function when the
PPX is disabled as it may create noise.

This PPX library provides a special construct:

- ``[profiler.custom function_application]``

With ``function_application ::= <fun_name> <args>``.

This construct will be preprocessed as ``fun_name args``.

Structure of an attribute
-------------------------

An attribute is a decoration attached to the syntax tree that allows the PPX to
preprocess some part of the AST when reading them. It is composed of two parts:

.. code-block:: OCaml

   [@attribute_id payload]

An attribute is attached to:

- ``@``: the closest node (expression, patterns, etc.),

  ``let a = "preprocess this" [@attr_id payload]``, the attribute is attached to
  ``"preprocess this"``
- ``@@``: the closest block (type declaration, class fields, etc.),

  ``let preprocess this = "and this" [@@attr_id payload]``, the attribute is
  attached to the whole value binding
- ``@@@``: *floating attributes are not used here*

The grammar for attributes can be found `in this page
<https://ocaml.org/manual/attributes.html>`_.

In the case of our PPX, the expected values are the following.

``attribute_id``
^^^^^^^^^^^^^^^^

Allows to know the kind of functions we want to use (like ``@profiler.mark`` or
``@profiler.record_s``) and to link our PPX to all the ``attribute_ids`` it can
handle. *The use of* ``profiler.`` *allows to make sure we don't have any conflict
with another PPX.*

``payload``
^^^^^^^^^^^

The payload is made of two parts, the first one being optional:

.. code-block:: OCaml

   payload ::= record? args

   record ::= { fields }

   fields ::= field ; fields | empty

   field ::=
     | verbosity = (Notice | Info | Debug)
     | profiler_module = module_ident
     | metadata = <(string * string) list>
     | driver_ids = <(Prometheus | OpenTelemetry | Text | Json) list>

   args ::= <string> | <string list> | <function application> | ident | empty

As an example:

.. literalinclude:: ../../src/lib_ppx_profiler/test/test_ppx_profiler.ml
  :language: OCaml
  :start-after: [start:profile-example-10]
  :end-before: [end:profile-example-10]

will be preprocessed as

.. literalinclude:: ../../src/lib_ppx_profiler/test/test_ppx_profiler.ml
  :language: OCaml
  :start-after: [start:profile-example-11]
  :end-before: [end:profile-example-11]

.. _enabled-drivers:

Enabled drivers
^^^^^^^^^^^^^^^

When enabling the ppx with ``TEZOS_PPX_PROFILER=<value>``, ``value`` can have
two possible types:

- A dummy one, all attributes will be preprocessed except the ones with a
  non-empty ``driver_ids`` field
- A list of driver ids like ``prometheus; opentelemetry`` that will allow to
  preprocess attributes:

  - with an empty ``driver_ids`` field
  - with a ``driver_ids`` field where one of the driver ids is also present in
    ``value``

Adding functionalities
----------------------

To add a function that needs to be accepted by our PPX (let's say we want to add
``my_new_function`` that was recently added to the ``Profiler`` module) the
following files need to edited:

- ``src/lib_ppx_profiler/rewriter.ml``:

  * Add a ``my_new_function_constant`` to ``Constants``
  * Add this constant to ``Constants.constants``
  * Add ``My_new_function of content`` to ``Rewriter.t``
  * Add a ``my_new_function key location`` constructor with its accepted
    payloads (usually ``Key.Apply``, ``Key.Ident`` and ``Key.List`` or
    ``Key.String``)

- If this function needs to accept a new kind of payload (like an integer)
  you'll need to edit ``src/lib_ppx_profiler/key.ml`` and the
  ``extract_key_from_payload`` function in ``Rewriter`` (you can look at `the
  ppxlib documentation
  <https://ocaml-ppx.github.io/ppxlib/ppxlib/matching-code.html>`_)
- ``src/lib_ppx_profiler/expression.ml`` where you'll just need to add
  ``Rewriter.my_new_function`` to the ``rewrite`` function
