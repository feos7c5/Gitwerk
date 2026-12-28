// C#: Roslyn, compiled to WebAssembly (see ../csharp).
import { serve } from "./shared.js";

serve(async () => {
  const { dotnet } = await import(new URL("./_framework/dotnet.js", location.href).href);
  const { getAssemblyExports, getConfig } = await dotnet.create();
  const { Assistant } = await getAssemblyExports(getConfig().mainAssemblyName);
  const names = await (await fetch("./refs/index.json")).json();
  await Promise.all(names.map(async (name) => {
    Assistant.AddReference(new Uint8Array(await (await fetch(`./refs/${name}`)).arrayBuffer()));
  }));
  return {
    setFiles: (json) => Assistant.SetFiles(json),
    complete: ({ path, text, position, explicit }) => Assistant.Complete(path, text, position, explicit),
    describe: (index) => Assistant.Describe(index),
    change: (index) => Assistant.Change(index),
  };
});
