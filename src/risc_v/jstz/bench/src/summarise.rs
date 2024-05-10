// SPDX-FileCopyrightText: 2024 TriliTech <contact@trili.tech>
//
// SPDX-License-Identifier: MIT

use crate::inbox::InboxFile;
use crate::Result;
use serde::Deserialize;
use std::fs::read_to_string;
use std::path::Path;
use std::time::Duration;

pub fn handle_summarise(inbox: Box<Path>, logs: Box<Path>) -> Result<()> {
    let inbox = InboxFile::load(&inbox)?;

    let logs = read_to_string(&logs)?
        .lines()
        .map(serde_json::from_str)
        .filter_map(|l| l.map(LogLine::classify).transpose())
        .collect::<std::result::Result<Vec<_>, _>>()?;

    let levels = logs_to_levels(logs)?;

    if inbox.0.len() != levels.len() {
        return Err(format!(
            "InboxFile contains {} levels, found {} in logs",
            inbox.0.len(),
            levels.len()
        )
        .into());
    }

    for (i, level) in levels.into_iter().enumerate() {
        println!(
            "Level {i}\n{level}",
        );
    }

    Ok(())
}

fn logs_to_levels(logs: Vec<LogType>) -> Result<Vec<Level>> {
    let mut levels = Vec::new();

    let mut level = Level::default();

    for line in logs.into_iter() {
        match line {
            LogType::StartOfLevel(l) => {
                if level == Level::default() {
                    level.duration = l.elapsed
                } else {
                    return Err(format!("StartOfLevel message not at start of level {level:?}").into());
                }
            }
            LogType::EndOfLevel(l) => {
                level.duration = l.elapsed - level.duration;
                levels.push(level);
                level = Default::default();
            }
            LogType::Deploy(l) => level.deployments.push(l),
            LogType::Success(l) => level.executions.push(l)
        }
    }

    if level != Level::default() {
        return Err("Final level missing EndOfLevel message {last:?}".into());
    }

    Ok(levels)
}

#[derive(Deserialize, Debug, PartialEq)]
struct LogLine {
    elapsed: Duration,
    message: String,
}

impl LogLine {
    fn classify(self) -> Option<LogType> {
        let m = &self.message;

        if m.starts_with(SOL) {
            Some(LogType::StartOfLevel(self))
        } else if m.starts_with(EOL) {
            Some(LogType::EndOfLevel(self))
        } else if m.starts_with(DEPLOY) {
            Some(LogType::Deploy(self))
        } else if m.starts_with(SUCCESS) {
            Some(LogType::Success(self))
        } else {
            None
        }
    }
}

enum LogType {
    StartOfLevel(LogLine),
    Deploy(LogLine),
    Success(LogLine),
    EndOfLevel(LogLine),
}

const SOL: &str = "Message: Internal(StartOfLevel)";
const DEPLOY: &str = "[ð\u{9f}\u{93}\u{9c}] Smart function deployed";
const SUCCESS: &str = "ð\u{9f}\u{9a}\u{80} Smart function executed successfully";
const EOL: &str = "Internal message: end of level";

#[derive(Default, Debug, PartialEq)]
struct Level {
    duration: Duration,
    deployments: Vec<LogLine>,
    executions: Vec<LogLine>
}

impl std::fmt::Display for Level {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "\tElapsed: {:?}\tDeployments: {:?}\tExecutions: {:?}",
            self.duration,
            self.deployments.len(),
            self.executions.len()
        )
    }
}
