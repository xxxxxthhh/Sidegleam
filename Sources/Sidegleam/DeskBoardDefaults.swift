extension PositionImport {
    /// DeskBoard's built-in lists (Config.defaultSessions, defaultCrypto and defaultMacros), offered only where DeskBoard
    /// itself would fall back to them. Rows are built-in content, never read from the selected file.
    enum Suggestion: CaseIterable {
        case asia, us, crypto, macro

        var lists: [(Group, [Input])] {
            switch self {
            case .asia: [(.stock, Self.asiaStocks), (.index, Self.asiaIndices)]
            case .us: [(.stock, Self.usStocks), (.index, Self.usIndices)]
            case .crypto: [(.crypto, Self.cryptoInputs)]
            case .macro: [(.macro, Self.macros)]
            }
        }
        var count: Int { lists.reduce(0) { $0 + $1.1.count } }

        // Exchange-suffixed listings need a provider code checked by the user; no listing is inferred.
        private static let asiaStocks: [Input] = ([
            ("2330.TW", "台积电"), ("2454.TW", "联发科"), ("2317.TW", "鸿海"), ("2308.TW", "台达电"),
            ("005930.KS", "三星电子"), ("000660.KS", "SK 海力士"), ("0700.HK", "腾讯"), ("9988.HK", "阿里巴巴"),
            ("0981.HK", "中芯国际"), ("1810.HK", "小米集团"), ("9984.T", "软银集团"), ("8035.T", "东京电子"),
            ("6857.T", "爱德万"), ("6146.T", "迪思科"), ("688256.SS", "寒武纪"), ("300308.SZ", "中际旭创"),
            ("002371.SZ", "北方华创"), ("688825.SS", "长鑫科技"),
        ] as [(String, String)]).map { Input($0.0, $0.1, blankTarget: true) }
        private static let asiaIndices: [Input] = [
            Input("000001.SS", "上证指数"), Input("^HSI", "恒生指数"), Input("^N225", "日经 225"), Input("^KS11", "韩国 KOSPI"),
            Input("^TWII", "台湾加权"), Input("159915.SZ", "创业板 ETF"), Input("588000.SS", "科创 50 ETF"), Input("3032.HK", "恒生科技 ETF"),
        ]
        private static let usStocks: [Input] = [
            Input("NVDA", "英伟达"), Input("GOOGL", "谷歌"), Input("MSFT", "微软"), Input("AMZN", "亚马逊"),
            Input("AVGO", "博通"), Input("TSM", "台积电"), Input("META", "Meta"),
            Input("ANT", "Anthropic", blankTarget: true), // Meaning unclear: shown for reference only.
            Input("ASML", "ASML"), Input("MU", "美光"), Input("ORCL", "甲骨文"), Input("AMD", "AMD"),
            Input("INTC", "英特尔"), Input("PLTR", "Palantir"), Input("LRCX", "泛林集团"), Input("ANET", "Arista"),
            Input("VRT", "Vertiv"), Input("CRWV", "CoreWeave"),
        ]
        private static let usIndices: [Input] = [
            Input("^DJI", "道琼斯"), Input("^GSPC", "标普 500"), Input("^IXIC", "纳斯达克"),
            Input("^RUT", "罗素 2000"), Input("^SOX", "费城半导体"), Input("^NDX", "纳指 100"),
        ]
        // Numbered Yahoo codes keep an empty target: digits are never dropped to guess a pair.
        private static let cryptoInputs: [Input] = [
            Input("BTC-USD", "比特币"), Input("ETH-USD", "以太坊"), Input("SOL-USD", "Solana"), Input("BNB-USD", "BNB"),
            Input("XRP-USD", "XRP"), Input("DOGE-USD", "狗狗币"),
            Input("HYPE32196-USD", "Hyperliquid", blankTarget: true), Input("TAO22974-USD", "Bittensor", blankTarget: true),
        ]
        private static let macros: [Input] = [
            Input("^TNX", "10 年美债", unit: "bp", decimals: 2), Input("^VIX", "VIX", unit: "pt", decimals: 2),
            Input("CNY=X", "美元/人民币", unit: "pct", decimals: 4), Input("JPY=X", "美元/日元", unit: "pct", decimals: 2),
            Input("GC=F", "黄金", unit: "pct", decimals: 1), Input("BZ=F", "布伦特", unit: "pct", decimals: 2),
        ]
    }
}
