use super::{with_session, Error, ResultData};
use moye_layout::{ProofKind, TextMatch};
use moye_model::{SourcePosition, SourceRange};
use serde::{Deserialize, Serialize};

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub(super) struct Query {
    session: u64,
    query: String,
    from: Option<SourcePosition>,
    #[serde(default)]
    backwards: bool,
    #[serde(default)]
    scripts: bool,
    #[serde(default)]
    variants: bool,
}

#[derive(Serialize)]
pub(super) struct Hit {
    range: SourceRange,
    before: String,
    text: String,
    after: String,
    protected: bool,
}

impl From<TextMatch<'_>> for Hit {
    fn from(hit: TextMatch<'_>) -> Self {
        Self {
            range: hit.range,
            before: hit.before.to_owned(),
            text: hit.text.to_owned(),
            after: hit.after.to_owned(),
            protected: hit.protected,
        }
    }
}

#[derive(Serialize)]
pub(super) struct Suspect {
    #[serde(flatten)]
    hit: Hit,
    kind: &'static str,
    suggestion: Option<char>,
    page: Option<usize>,
}

pub(super) fn proofread(session: u64, from: Option<SourcePosition>) -> Result<ResultData, Error> {
    with_session(session, |state| {
        let batch = state.layout.proofread(from)?;
        let items = batch
            .items
            .into_iter()
            .map(|item| Suspect {
                hit: item.hit.into(),
                kind: match item.kind {
                    ProofKind::Width => "width",
                    ProofKind::Repeated => "repeated",
                    ProofKind::Number => "number",
                    ProofKind::Unpaired => "unpaired",
                },
                suggestion: item.suggestion,
                page: item.page,
            })
            .collect();
        Ok(ResultData::Proofread {
            items,
            next: batch.next,
        })
    })
}

pub(super) fn find(request: Query) -> Result<ResultData, Error> {
    with_session(request.session, |state| {
        let hit = state.layout.find_text(
            &request.query,
            request.from,
            request.backwards,
            request.scripts,
            request.variants,
        )?;
        Ok(ResultData::FindText {
            hit: hit.map(Into::into),
        })
    })
}
