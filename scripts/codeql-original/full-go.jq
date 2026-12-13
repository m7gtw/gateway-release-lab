# Inspect the raw CodeQL CLI document before handing it to the official uploader.
# GitHub's REST export is a normalized subset, and may lack the incrementalMode field.
.version == "2.1.0" and (.runs | length == 1) and (.runs[0] |
  .tool.driver.name == "CodeQL" and .tool.driver.semanticVersion == "2.27.6" and
  (.conversion == null) and ((.results | type) == "array") and
  ((.automationDetails.id // "/language:go/") | test("^/language:go/?$")) and
  ((.properties.incrementalMode // "") == "") and
  all(.tool.extensions[]?; (.name | test("pr-diff-range"; "i")) == false) and
  any(.tool.extensions[]?; .name == "codeql/go-queries" and (.rules | length) > 0) and
  all(.invocations[]?; .executionSuccessful != false) and
  all(.results[]; (.partialFingerprints | type == "object" and length > 0)))
