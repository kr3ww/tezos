
use crate::Error;
use mir::parser::Parser;

#[derive(uniffi::Object, Debug)]
pub struct Micheline(pub(crate) Vec<u8>);

#[uniffi::export]
impl Micheline {
    #[doc = "Build a micheline value."]
    #[uniffi::constructor]
    pub fn new(micheline: &str) -> Result<Self, Error> {
        Ok(Self(
            Parser::new()
                .parse(micheline)
                .map_err(|err| Error::Parsing(err.to_string()))?
                .encode(),
        ))
    }

    #[doc = "Build a micheline script."]
    #[uniffi::constructor]
    pub fn script(micheline: &str) -> Result<Self, Error> {
        Ok(Self(
            Parser::new()
                .parse_top_level(micheline)
                .map_err(|err| Error::Parsing(err.to_string()))?
                .encode(),
        ))
    }

    #[doc = "Encode the micheline."]
    pub fn encode(&self) -> Vec<u8> {
        self.0.clone()
    }
}

// PyTest: Micheline.script("parameter unit ; storage unit ; code { CDR ; NIL operation ; PAIR }").encode().hex()

// Micheline in mir::ast::micheline / Prim in mir::lexer / Annotations in mir::ast::annotations
