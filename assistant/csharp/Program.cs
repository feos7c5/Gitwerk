// Gezweig's C# assistant: keeps the user's project in a Roslyn workspace and answers completion requests.
using System.Runtime.InteropServices.JavaScript;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using Microsoft.CodeAnalysis;
using Microsoft.CodeAnalysis.Completion;
using Microsoft.CodeAnalysis.CSharp;
using Microsoft.CodeAnalysis.Host.Mef;
using Microsoft.CodeAnalysis.Text;

Console.WriteLine("ready");

public static partial class Assistant
{
    private const string GlobalUsings = "GlobalUsings.gitwerk.cs";
    private const int MaxItems = 150;

    private static readonly List<MetadataReference> references = [];
    private static readonly Dictionary<string, string> sources = [];   // path in the repository -> text of every .cs file
    private static readonly Dictionary<string, string> projects = [];  // path -> text of every .csproj/.props file

    private static AdhocWorkspace? workspace;
    private static ProjectId? projectId;
    private static string? loadedKey;
    private static readonly Dictionary<string, DocumentId> documents = [];

    private static Document? lastDocument;
    private static List<CompletionItem> lastItems = [];

    [JSExport]
    public static void AddReference(byte[] assembly) => references.Add(MetadataReference.CreateFromImage(assembly));

    /// The project as JSON { path: text } with every .cs, .csproj and .props file. Only differences are applied.
    [JSExport]
    public static void SetFiles(string json)
    {
        var newSources = new Dictionary<string, string>();
        var newProjects = new Dictionary<string, string>();
        foreach (var (path, text) in JsonNode.Parse(json)!.AsObject())
            (path.EndsWith(".cs", StringComparison.OrdinalIgnoreCase) ? newSources : newProjects)[path] = (string?)text ?? "";

        var sameProjects = newProjects.Count == projects.Count
            && newProjects.All(entry => projects.TryGetValue(entry.Key, out var text) && text == entry.Value);
        if (sameProjects && loadedKey is not null && newSources.Keys.ToHashSet().SetEquals(sources.Keys))
        {
            var solution = workspace!.CurrentSolution;
            foreach (var (path, text) in newSources)
                if (sources[path] != text && documents.TryGetValue(path, out var id))
                    solution = solution.WithDocumentText(id, SourceText.From(text));
            workspace.TryApplyChanges(solution);
        }
        else
        {
            loadedKey = null;
        }
        Replace(sources, newSources);
        Replace(projects, newProjects);
    }

    private static void Replace(Dictionary<string, string> target, Dictionary<string, string> values)
    {
        target.Clear();
        foreach (var (key, value) in values) target[key] = value;
    }

    /// JSON: { "from": Int, "complete": Bool, "items": [{ "l": label, "k": kind, "d": detail, "i": index }] }
    [JSExport]
    public static async Task<string> Complete(string path, string text, int position, bool isExplicit)
    {
        var document = Open(path, text);
        var service = CompletionService.GetService(document);
        position = Math.Clamp(position, 0, text.Length);
        if (service is null) return Empty(position);

        // In the middle of a word Roslyn would stay silent, because it expects the list to be open already.
        var trigger = isExplicit || position == 0 || IsWord(text[position - 1]) || AfterKeyword().IsMatch(text.AsSpan(0, position))
            ? CompletionTrigger.Invoke
            : CompletionTrigger.CreateInsertionTrigger(text[position - 1]);
        if (trigger.Kind == CompletionTriggerKind.Insertion
            && !service.ShouldTriggerCompletion(SourceText.From(text), position, trigger)) return Empty(position);

        var list = await service.GetCompletionsAsync(document, position, trigger);
        if (list.ItemsList.Count == 0) return Empty(position);

        var from = list.Span.Start;
        var typed = text[from..position];
        var matches = list.ItemsList
            .Select(item => (item, rank: Rank(item.FilterText, typed)))
            .Where(entry => entry.rank >= 0)
            .OrderBy(entry => entry.rank)
            .ThenByDescending(entry => entry.item.Rules.MatchPriority)
            .ThenBy(entry => entry.item.SortText, StringComparer.OrdinalIgnoreCase)
            .ToList();
        lastDocument = document;
        lastItems = matches.Take(MaxItems).Select(entry => entry.item).ToList();

        var items = new JsonArray();
        for (var index = 0; index < lastItems.Count; index++)
        {
            var item = lastItems[index];
            var entry = new JsonObject
            {
                ["l"] = item.DisplayText + item.DisplayTextSuffix,
                ["k"] = Kind(item),
                ["i"] = index,
            };
            if (item.DisplayTextSuffix.Length > 0) entry["t"] = item.DisplayText;
            if (item.IsComplexTextEdit) entry["x"] = true; // needs Change(), e.g. overrides
            if (item.InlineDescription.Length > 0) entry["d"] = item.InlineDescription;
            items.Add((JsonNode)entry);
        }
        return new JsonObject { ["from"] = from, ["complete"] = matches.Count <= MaxItems, ["items"] = items }.ToJsonString();
    }

    /// Signature and documentation of an item from the last answer.
    [JSExport]
    public static async Task<string> Describe(int index)
    {
        if (lastDocument is null || index < 0 || index >= lastItems.Count) return "";
        var service = CompletionService.GetService(lastDocument);
        var description = service is null ? null : await service.GetDescriptionAsync(lastDocument, lastItems[index]);
        return description?.Text ?? "";
    }

    /// What to insert, as JSON { "edits": [{ "from", "to", "text" }], "caret" }. Usually just the name; overrides bring their whole body.
    [JSExport]
    public static async Task<string> Change(int index)
    {
        if (lastDocument is null || index < 0 || index >= lastItems.Count) return "";
        var service = CompletionService.GetService(lastDocument);
        if (service is null) return "";
        var change = await service.GetChangeAsync(lastDocument, lastItems[index]);
        var edit = new JsonObject
        {
            ["from"] = change.TextChange.Span.Start,
            ["to"] = change.TextChange.Span.End,
            ["text"] = (change.TextChange.NewText ?? "").Replace("\r\n", "\n"),
        };
        return new JsonObject { ["edits"] = new JsonArray((JsonNode)edit), ["caret"] = change.NewPosition }.ToJsonString();
    }

    private static string Empty(int position) =>
        new JsonObject { ["from"] = position, ["complete"] = false, ["items"] = new JsonArray() }.ToJsonString();

    private static bool IsWord(char character) => char.IsLetterOrDigit(character) || character == '_';

    /// Smaller is better, -1 means no match: same start, same start ignoring case, capitals (gsi -> GetServiceInfo), inside.
    private static int Rank(string name, string typed)
    {
        if (typed.Length == 0) return 0;
        if (name.StartsWith(typed, StringComparison.Ordinal)) return 0;
        if (name.StartsWith(typed, StringComparison.OrdinalIgnoreCase)) return 1;
        var capitals = string.Concat(name.Where((letter, at) => at == 0 || char.IsUpper(letter)));
        if (capitals.StartsWith(typed, StringComparison.OrdinalIgnoreCase)) return 2;
        return typed.Length > 1 && name.Contains(typed, StringComparison.OrdinalIgnoreCase) ? 3 : -1;
    }

    /// Names of CodeMirror's completion icons.
    private static string Kind(CompletionItem item)
    {
        foreach (var tag in item.Tags)
        {
            switch (tag)
            {
                case "Class" or "Structure" or "Delegate" or "Record": return "class";
                case "Interface": return "interface";
                case "Enum": return "enum";
                case "EnumMember" or "Constant": return "constant";
                case "Method" or "ExtensionMethod" or "Operator": return "method";
                case "Property" or "Field" or "Event": return "property";
                case "Local" or "Parameter" or "RangeVariable": return "variable";
                case "Namespace" or "Module": return "namespace";
                case "TypeParameter": return "type";
                case "Keyword": return "keyword";
                case "Snippet": return "text";
            }
        }
        return "text";
    }

    // ---- Project

    /// Loads the project the file belongs to (its .csproj plus the projects that one references) and updates the text.
    private static Document Open(string path, string text)
    {
        sources[path] = text;
        var folders = FoldersFor(path);
        var key = string.Join("|", folders);
        if (workspace is null || key != loadedKey) Load(folders, key);

        var solution = workspace!.CurrentSolution;
        if (!documents.TryGetValue(path, out var id))
        {
            id = DocumentId.CreateNewId(projectId!);
            documents[path] = id;
            solution = solution.AddDocument(id, path, SourceText.From(text), filePath: path);
        }
        else
        {
            solution = solution.WithDocumentText(id, SourceText.From(text));
        }
        workspace.TryApplyChanges(solution);
        return workspace.CurrentSolution.GetDocument(id)!;
    }

    private static void Load(List<string> folders, string key)
    {
        workspace ??= new AdhocWorkspace(MefHostServices.DefaultHost);
        workspace.ClearSolution();
        documents.Clear();
        projectId = ProjectId.CreateNewId();
        var parse = new CSharpParseOptions(LanguageVersion.Preview, DocumentationMode.Parse,
            preprocessorSymbols: ["DEBUG", "TRACE", "NET", "NETCOREAPP", "NET8_0_OR_GREATER", "NET9_0_OR_GREATER", "NET10_0_OR_GREATER", "NET10_0"]);
        var options = new CSharpCompilationOptions(OutputKind.ConsoleApplication, allowUnsafe: true,
            nullableContextOptions: NullableContextOptions.Enable, concurrentBuild: false);
        var solution = workspace.CurrentSolution.AddProject(ProjectInfo.Create(projectId, VersionStamp.Create(),
            "Project", "Project", LanguageNames.CSharp, parseOptions: parse, compilationOptions: options, metadataReferences: references));
        foreach (var (path, text) in sources)
        {
            if (!IsInside(path, folders)) continue;
            var id = DocumentId.CreateNewId(projectId);
            documents[path] = id;
            solution = solution.AddDocument(id, path, SourceText.From(text), filePath: path);
        }
        solution = solution.AddDocument(DocumentId.CreateNewId(projectId), GlobalUsings, SourceText.From(ImplicitUsings(folders)));
        workspace.TryApplyChanges(solution);
        loadedKey = key;
    }

    private static string Folder(string path) => path.Contains('/') ? path[..path.LastIndexOf('/')] : "";

    private static bool IsInside(string path, List<string> folders) =>
        folders.Count == 0 || folders.Any(folder => folder.Length == 0 || path.StartsWith(folder + "/", StringComparison.Ordinal));

    /// Folder of the nearest .csproj above the file and of every project it references. Empty: no project file, take everything.
    private static List<string> FoldersFor(string path)
    {
        var projectFiles = projects.Keys.Where(name => name.EndsWith(".csproj", StringComparison.OrdinalIgnoreCase)).ToList();
        var own = projectFiles
            .Where(name => IsInside(path, [Folder(name)]))
            .OrderByDescending(name => Folder(name).Length)
            .FirstOrDefault();
        if (own is null) return [];
        var found = new List<string>();
        var queue = new Queue<string>([own]);
        while (queue.TryDequeue(out var project))
        {
            if (found.Contains(project)) continue;
            found.Add(project);
            foreach (Match match in ProjectReference().Matches(projects[project]))
            {
                var target = Resolve(Folder(project), match.Groups[1].Value);
                if (projects.ContainsKey(target)) queue.Enqueue(target);
            }
        }
        return found.Select(Folder).Distinct().ToList();
    }

    private static string Resolve(string folder, string relative)
    {
        var parts = folder.Split('/', StringSplitOptions.RemoveEmptyEntries).ToList();
        foreach (var part in relative.Replace('\\', '/').Split('/', StringSplitOptions.RemoveEmptyEntries))
        {
            if (part == "..") { if (parts.Count > 0) parts.RemoveAt(parts.Count - 1); }
            else if (part != ".") parts.Add(part);
        }
        return string.Join('/', parts);
    }

    [GeneratedRegex("\\b(override|new|partial|using|is|as|case|return|await|throw) $", RegexOptions.RightToLeft)]
    private static partial Regex AfterKeyword();

    [GeneratedRegex("<ProjectReference\\s+Include\\s*=\\s*\"([^\"]+)\"", RegexOptions.IgnoreCase)]
    private static partial Regex ProjectReference();

    [GeneratedRegex("<Using\\s+Include\\s*=\\s*\"([^\"]+)\"", RegexOptions.IgnoreCase)]
    private static partial Regex UsingItem();

    /// The namespaces the .NET SDK imports by itself, plus the ones listed in the project files.
    private static string ImplicitUsings(List<string> folders)
    {
        var relevant = projects.Where(entry => folders.Contains(Folder(entry.Key)) || !entry.Key.EndsWith(".csproj", StringComparison.OrdinalIgnoreCase))
            .Select(entry => entry.Value).ToList();
        var names = new SortedSet<string>(StringComparer.Ordinal);
        if (relevant.Count == 0 || relevant.Any(text => text.Contains("<ImplicitUsings>enable", StringComparison.OrdinalIgnoreCase)
                                                     || text.Contains("<ImplicitUsings>true", StringComparison.OrdinalIgnoreCase)))
        {
            names.UnionWith(["System", "System.Collections.Generic", "System.IO", "System.Linq", "System.Net.Http",
                             "System.Threading", "System.Threading.Tasks"]);
            if (relevant.Any(text => text.Contains("Microsoft.NET.Sdk.Web\"", StringComparison.OrdinalIgnoreCase)))
                names.UnionWith(["System.Net.Http.Json", "Microsoft.AspNetCore.Builder", "Microsoft.AspNetCore.Hosting",
                                 "Microsoft.AspNetCore.Http", "Microsoft.AspNetCore.Routing", "Microsoft.Extensions.Configuration",
                                 "Microsoft.Extensions.DependencyInjection", "Microsoft.Extensions.Hosting", "Microsoft.Extensions.Logging"]);
        }
        foreach (var text in relevant)
            foreach (Match match in UsingItem().Matches(text)) names.Add(match.Groups[1].Value);
        return string.Concat(names.Select(name => $"global using global::{name};\n"));
    }
}
