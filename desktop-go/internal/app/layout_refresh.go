package app



// refreshWindowLayout 仅用于启动时初始布局；运行期尺寸变化不再触发 Refresh。

func (a *Application) refreshWindowLayout() {

	if a.layoutRefreshing {

		return

	}

	a.layoutRefreshing = true

	defer func() { a.layoutRefreshing = false }()

	if a.rootContent != nil {

		a.rootContent.Refresh()

	}

}


