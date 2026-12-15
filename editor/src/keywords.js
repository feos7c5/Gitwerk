// Keyword and snippet completion for languages whose CodeMirror mode brings no completion of its own.
// (JavaScript/TypeScript, HTML, CSS, Python, SQL, PHP, JSON … already complete via their language packages.)

const words = (text) => text.trim().split(/\s+/);

const keywords = {
  "Swift": words(`associatedtype class deinit enum extension fileprivate func import init inout internal let open
    operator private precedencegroup protocol public rethrows static struct subscript typealias var break case catch
    continue default defer do else fallthrough for guard if in repeat return throw switch where while as Any await
    async false is nil self Self super throws true try actor some any mutating nonmutating override required
    convenience lazy weak unowned final dynamic optional get set willSet didSet print String Int Double Bool Array
    Dictionary Set Optional Result Error Task MainActor Sendable Codable Equatable Hashable Identifiable View State
    Binding Environment Observable ObservableObject Published body some`),
  "Kotlin": words(`as break class continue do else false for fun if in interface is null object package return super
    this throw true try typealias typeof val var when while by catch constructor delegate dynamic field file finally
    get import init param property receiver set setparam where actual abstract annotation companion const crossinline
    data enum expect external final infix inline inner internal lateinit noinline open operator out override private
    protected public reified sealed suspend tailrec vararg println listOf mapOf setOf mutableListOf String Int Long
    Double Boolean Unit Any Nothing`),
  "Ruby": words(`alias and begin break case class def defined? do else elsif end ensure false for if in module next nil
    not or redo rescue retry return self super then true undef unless until when while yield puts require
    require_relative attr_accessor attr_reader attr_writer private protected public each map select reject`),
  "Shell": words(`if then else elif fi case esac for select while until do done in function time echo printf read
    local export readonly return exit set unset shift source cd pwd ls cp mv rm mkdir rmdir touch cat grep sed awk
    find xargs sort uniq head tail wc chmod chown curl wget git tar gzip test true false`),
  "Go": words(`break case chan const continue default defer else fallthrough for func go goto if import interface map
    package range return select struct switch type var append cap close complex copy delete imag len make new panic
    print println real recover bool byte complex64 complex128 error float32 float64 int int8 int16 int32 int64 rune
    string uint uint8 uint16 uint32 uint64 uintptr true false iota nil fmt Println Printf Sprintf Errorf`),
  "Rust": words(`as async await break const continue crate dyn else enum extern false fn for if impl in let loop match
    mod move mut pub ref return self Self static struct super trait true type unsafe use where while Box Option Some
    None Result Ok Err String Vec HashMap HashSet println format vec assert assert_eq derive Debug Clone Copy
    Default PartialEq Eq Hash impl`),
  "C": words(`auto break case char const continue default do double else enum extern float for goto if inline int long
    register restrict return short signed sizeof static struct switch typedef union unsigned void volatile while
    bool true false NULL include define ifdef ifndef endif printf scanf malloc free memcpy memset strlen size_t`),
  "C++": words(`alignas alignof and asm auto bool break case catch char class const constexpr const_cast continue
    decltype default delete do double dynamic_cast else enum explicit export extern false float for friend goto if
    inline int long mutable namespace new noexcept nullptr operator private protected public register
    reinterpret_cast return short signed sizeof static static_cast struct switch template this throw true try
    typedef typeid typename union unsigned using virtual void volatile while include define std string vector map
    unique_ptr shared_ptr make_unique make_shared cout endl`),
  "Java": words(`abstract assert boolean break byte case catch char class const continue default do double else enum
    extends final finally float for goto if implements import instanceof int interface long native new package
    private protected public return short static strictfp super switch synchronized this throw throws transient try
    void volatile while true false null var record String Integer List Map ArrayList HashMap System out println
    Override`),
  "C#": words(`abstract as base bool break byte case catch char checked class const continue decimal default delegate
    do double else enum event explicit extern false finally fixed float for foreach goto if implicit in int interface
    internal is lock long namespace new null object operator out override params private protected public readonly
    ref return sbyte sealed short sizeof stackalloc static string struct switch this throw true try typeof uint ulong
    unchecked unsafe ushort using var virtual void volatile while async await record get set init Console WriteLine
    List Dictionary Task`),
  "Dart": words(`abstract as assert async await break case catch class const continue covariant default deferred do
    dynamic else enum export extends extension external factory false final finally for Function get hide if
    implements import in interface is late library mixin new null on operator part required rethrow return set show
    static super switch sync this throw true try typedef var void while with yield print String int double bool List
    Map Future Stream Widget StatelessWidget StatefulWidget BuildContext`),
  "Lua": words(`and break do else elseif end false for function goto if in local nil not or repeat return then true
    until while print pairs ipairs require table string math tostring tonumber type`),
  "Perl": words(`my our local sub if elsif else unless while until for foreach last next redo return use require
    package print printf die warn chomp split join push pop shift unshift keys values defined undef`),
  "R": words(`if else repeat while function for in next break TRUE FALSE NULL Inf NaN NA library require
    print cat paste c list data.frame matrix vector length sum mean apply lapply sapply`),
  "Scala": words(`abstract case catch class def do else extends false final finally for forSome if implicit import
    lazy match new null object override package private protected return sealed super this throw trait try true
    type val var while with yield given using enum then println Option Some None List Map Seq`),
  "Objective-C": words(`@interface @implementation @end @property @synthesize @protocol @class @selector @autoreleasepool
    self super nil YES NO id instancetype nonatomic strong weak copy assign readonly readwrite NSString NSArray
    NSDictionary NSLog alloc init return if else for while`),
  "PowerShell": words(`begin break catch class continue data define do dynamicparam else elseif end exit filter finally
    for foreach from function if in param process return switch throw trap try until using var while Write-Host
    Write-Output Get-ChildItem Set-Location Get-Content Set-Content`),
  "Dockerfile": words(`FROM RUN CMD LABEL EXPOSE ENV ADD COPY ENTRYPOINT VOLUME USER WORKDIR ARG ONBUILD STOPSIGNAL
    HEALTHCHECK SHELL AS`),
  "Haskell": words(`case class data default deriving do else foreign if import in infix infixl infixr instance let
    module newtype of then type where Maybe Just Nothing Either Left Right IO String Int Bool True False map filter
    foldr foldl putStrLn show return`),
  "Elixir": words(`def defp defmodule do end if else unless case cond fn when import alias require use true false nil`),
  "Groovy": words(`def class interface enum extends implements import package return if else for while switch case
    break continue try catch finally throw new this super true false null println`),
};

export function keywordCompletion(currentLanguage) {
  return (context) => {
    const list = keywords[currentLanguage()];
    if (!list) return null;
    const word = context.matchBefore(/[\w@-]+/);
    if (!word || (word.from === word.to && !context.explicit)) return null;
    return {
      from: word.from,
      options: list.map((label) => ({ label, type: "keyword" })),
      validFor: /^[\w@-]*$/,
    };
  };
}
