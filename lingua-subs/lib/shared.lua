--[[
    The one table every module shares.

    Each module puts the functions and values the others need in here,
    and reaches the others through it. A call such as S.display() looks
    the function up at the moment it runs, so it never matters which
    file was loaded first or where in a file a function is written.
]]

return {
    actions = {},       -- everything the menus and keys can do, by name
}
