return {
    "tenfyzhong/rex-tabnum",
    lazy = true,
    events = function()
        require("rex-tabnum").start(rex, {
            tab_scope = "session", -- "global" for continuous vertical tab numbers
        })
    end,
}
