import SwiftUI

extension ContactSheet {
  var searchBar: some View {
    HStack(spacing: 11) {
      Image(systemName: "magnifyingglass").foregroundStyle(Color.ash)
      TextField("搜索主体、场景、拍摄时间或文件名", text: $g.filterText).textFieldStyle(.plain)
        .focused($searchFocus).onSubmit { g.find(g.filterText) }
      if !g.query.isEmpty {
        Text(PhotoQuery(g.query).rangeLabel).font(.caption).foregroundStyle(Color.ash)
        Text("\(g.filtered.count) 张").monospacedDigit().foregroundStyle(Color.tintMint)
      }
      Button {
        searching = false
        g.find("")
      } label: {
        Image(systemName: "xmark.circle.fill")
      }.buttonStyle(.plain).keyboardShortcut(.cancelAction)
    }.padding(.horizontal, 20).frame(height: 40).background(Color.pane)
  }
  func results(_ list: [PhotoFile]) -> some View {
    let groups = Dictionary(grouping: list) { g.dates[$0.path] ?? "" }
    return GeometryReader { proxy in
      let cols = proxy.size.width > 1090 ? 5 : 4
      let width = floor((proxy.size.width - 36 - 7 * CGFloat(cols - 1)) / CGFloat(cols))
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 12) {
          ForEach(groups.keys.sorted(by: >), id: \.self) { day in
            let items = groups[day] ?? []
            HStack(spacing: 10) {
              Text(day.isEmpty ? "日期待确认" : day).font(.headline)
              Text("\(items.count) 张").font(.caption).foregroundStyle(Color.ash)
              Spacer()
              if !g.cleaning && g.view.shelf != .rejects && g.view.shelf != .finished {
                Button("选中这天的结果") {
                  g.change(
                    items.filter {
                      g.marks[$0.path]?.rejected != true && !g.finished.contains($0.path)
                    }, .include)
                }.font(.caption).buttonStyle(.plain).foregroundStyle(Color.tintMint)
              }
            }.padding(.top, 10)
            LazyVGrid(
              columns: Array(repeating: GridItem(.fixed(width), spacing: 7), count: cols),
              spacing: 7
            ) {
              ForEach(items) { f in cell(f, width, width * 0.7) }
            }
          }
        }.padding(.horizontal, 18).padding(.bottom, 16)
      }
    }
  }
}
