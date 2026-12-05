@{
    RootModule = 'DirTreeStats.psm1'
    ModuleVersion = '3.1.0'
    GUID = '1027328f-df18-46a3-9b98-cac958510208'
    Author = 'lowestprime'
    Description = 'Fast sorted directory trees with customizable colors and one-scan Markdown/Text/CSV/JSON exports.'
    PowerShellVersion = '7.4'
    CompatiblePSEditions = @('Core')
    FunctionsToExport = @('Show-DirTreeStats')
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
    PrivateData = @{
        PSData = @{
            Tags = @('FileSystem', 'Directory', 'Tree', 'Statistics')
            ReleaseNotes = '3.1.0: first public release; Ocean/Sunset/Mono themes, icons, Markdown/Text/CSV/JSON exports and safe output naming.'
        }
    }
}
