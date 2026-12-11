import ComposableArchitecture
import Testing
@testable import QueuedPresentationDemo

@MainActor
struct RoomHeaderTests {
	@Test(arguments: [false, true])
	func acknowledgingAMentionRestoresOnlyACurrentOfflineCondition(reconnectWhileInterrupted: Bool) throws {
		let stream = Store(initialState: StreamFeature.State()) { StreamFeature() } withDependencies: {
			$0.uuid = .incrementing
			$0.presentationClock = AnyClock(TestClock<Duration>())
		}
		let header = stream.scope(state: \.header, action: \.header)
		header.send(.connectionChanged(isOnline: false))
		#expect(header.notice == nil)
		stream.reportVisiblePresenters()
		#expect(header.notice == .offline)

		header.send(.mentionReceived)
		stream.reportVisiblePresenters()
		let mentionID = try #require(header.$notice.entries.first { $0.request == .mention }?.id)
		#expect(header.notice == .mention)
		header.send(.connectionChanged(isOnline: false))
		#expect(header.$notice.entries.filter { $0.request == .offline }.count == 1)
		if reconnectWhileInterrupted {
			header.send(.connectionChanged(isOnline: true))
			#expect(header.notice == .mention)
		}

		header.send(.notice(.presented(id: mentionID, .acknowledge)))
		header.send(.notice(.presented(id: mentionID, .acknowledge)))
		#expect(header.mentionsRead == 1)
		#expect(header.notice == (reconnectWhileInterrupted ? nil : .offline))
	}

	@Test func switchingRoomsDiscardsHeaderNoticesAndKeepsConnectionState() throws {
		let pager = Store(initialState: StreamPagesFeature.State()) { StreamPagesFeature() } withDependencies: {
			$0.uuid = .incrementing
			$0.presentationClock = AnyClock(TestClock<Duration>())
		}
		let room = pager.pages[0].id, other = pager.pages[1].id
		pager.send(.pages(.element(id: room, action: .header(.connectionChanged(isOnline: false)))))
		let id = try #require(pager.pages[id: room]?.header.$notice.entries.first?.id)
		pager.send(.pages(.element(id: room, action: .queue(.presentersChanged([id])))))
		#expect(pager.pages[id: room]?.header.notice == .offline)
		pager.send(.select(other))
		pager.send(.pages(.element(id: room, action: .header(.mentionReceived))))
		#expect(pager.pages[id: other]?.header.notice == nil)
		#expect(pager.pages[id: other]?.header.isOnline == true)
		pager.send(.select(room))
		let returned = try #require(pager.pages[id: room])
		#expect(returned.header.isOnline == false)
		#expect(!returned.header.$notice.hasRequest && returned.queue.activeInline.isEmpty)
	}
}
