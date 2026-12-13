# Model only the projection verified against full native CodeQL uploads.
# The SARIF REST export renumbers artifact indexes and materializes endLine.
def ensure(p; why): if p then . else error(why) end;
def text: type == "string" and length > 0;
def list(x): x | ensure(type == "array"; "array expected");
def loc:
  . as $loc | .physicalLocation as $p | $p.artifactLocation as $a |
  $a.uri | ensure(text and test("^[A-Za-z0-9_./-]+$") and
    (startswith("/")|not) and (split("/")|all(.!=".." and .!="." and .!="")); "relative source path expected") as $uri |
  $a.uriBaseId | ensure(.==null or .=="%SRCROOT%"; "unexpected source base") |
  $p.region | ensure((.startLine|type)=="number" and .startLine>0; "source region expected") |
  {uri:$uri,region:(. + {endLine:(.endLine // .startLine)}),message:$loc.message.text,id:$loc.id};
def tool:
  [.tool.driver,.tool.extensions[]?] | map({name,semanticVersion,
    rules:([.rules[]?|{id:(.id|ensure(text;"missing rule ID")),
      level:(.defaultConfiguration.level // "warning"),
      enabled:(if (.defaultConfiguration|type)=="object" and (.defaultConfiguration|has("enabled")) then .defaultConfiguration.enabled else true end),
      severity:(.properties["security-severity"]|if .==null then null else tonumber|ensure(.>=0 and .<=10;"invalid severity") end)}]|sort)}) | sort;
def navigation($source;$levels):
  . as $r | list(.locations) | ensure(length==1;"one primary expected") | map(loc) as $primary |
  ($r.partialFingerprints.primaryLocationLineHash|ensure(text;"missing primary fingerprint")) as $fp |
  (list($r.relatedLocations // []) | map(loc)) as $all |
  (if $source then $all[:100] else $all end) as $related |
  (list($r.codeFlows // []) | map(list(.threadFlows) | map(list(.locations) | map(.location|loc)))) as $flows |
  ($r.ruleId|ensure(text;"missing result rule")) as $rule |
  ($levels[$rule]|ensure(text;"unknown result rule")) as $default |
  ($r.level // $default | ensure(.=="none" or .=="note" or .=="warning" or .=="error";"invalid result level")) as $level |
  (list($r.suppressions // [])|ensure(length==0;"suppressed result requires full analysis")) |
  ($r.message.text|ensure(text;"missing result message")) as $message |
  {key:[$rule,$fp,$primary,$level], capped:($source and ($all|length)>100),
   related:$related, flows:$flows, message:$message};
def normalized($source):
  ensure(.version=="2.1.0" and (.runs|length)==1;"one SARIF run expected") | .runs[0] as $run | $run |
  tool as $tool | [$tool[].rules[]|{key:.id,value:.level}] |
  ensure((map(.key)|unique|length)==length;"ambiguous rule IDs")|from_entries as $levels |
  $run | {tool:$tool,results:(list(.results) | map(navigation($source;$levels)) | sort_by(.key) |
    ensure((map(.key)|unique|length)==length;"ambiguous primary identity"))};
def message_matches($raw;$visible):
  ($raw.message==$visible.message or
   ($raw.capped and ($raw.message|length)>4096 and
    ($raw.message|test("^[\\x00-\\x7f]+$")) and $visible.message==$raw.message[:4096])) and
  ([$visible.message|match("\\]\\(([0-9]+)\\)";"g")|.captures[0].string|tonumber] -
   [$visible.related[]|.id])==[];
ensure(length==1 and ($original|length)==1;"one JSON document expected") | .[0] as $remote |
$original[0] as $raw |
([$raw.runs[0].results[]| ((.relatedLocations // [])|length) - 100 | select(.>0)] | add // 0) as $excess |
(if $excess == 0 then $warning=="" else $warning=="\($excess) relatedLocations were ignored" end) and
(($raw|normalized(true)) as $a | ($remote|normalized(false)) as $b |
 $a.tool==$b.tool and ($a.results|length)==($b.results|length) and
 all(range(0;$a.results|length);
   . as $i | $a.results[$i] as $left | $b.results[$i] as $right |
   $left.key==$right.key and $left.related==$right.related and $left.flows==$right.flows and
   message_matches($left;$right)))
