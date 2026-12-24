import Foundation
import RalphCore

enum Demo {
    static func state() -> AppState {
        var state = AppState()
        state.preferences.shiftMode = "Linear"
        let today = Dates.dayString()
        state.items = [
            WorkItem(id:"demo:1",identifier:"ENG-128",title:"Give the video editor a smoother first run",workspace:.linear,project:"Creative tools",status:"In Progress",statusType:"started",priority:2,dueDate:today),
            WorkItem(id:"demo:2",identifier:"APP-42",title:"Polish the client handoff experience",workspace:.linear,project:"Studio App",status:"In Progress",statusType:"started",priority:2),
            WorkItem(id:"demo:3",identifier:"ENG-126",title:"Make empty states a little more helpful",workspace:.linear,project:"Creative tools",priority:3),
            WorkItem(id:"demo:4",identifier:"APP-39",title:"Review the new project overview",workspace:.linear,project:"Studio App",status:"In Review",statusType:"started",priority:3),
            WorkItem(id:"demo:5",identifier:"P-1",title:"Back up this week's meeting notes",priority:4),
            WorkItem(id:"demo:6",identifier:"ENG-122",title:"Check keyboard navigation in the media picker",workspace:.linear,project:"Creative tools",priority:4),
            WorkItem(id:"demo:7",identifier:"P-2",title:"Make space for a proper lunch break",priority:3),
            WorkItem(id:"demo:8",identifier:"APP-19",title:"Review the receipt upload flow",workspace:.linear,project:"Ledger",priority:3),
            WorkItem(id:"demo:9",identifier:"APP-28",title:"Refine the attendance overview",workspace:.linear,project:"Atlas: Platform",priority:3),
            WorkItem(id:"demo:10",identifier:"APP-36",title:"Check the mobile sign-up flow",workspace:.linear,project:"Field Notes: Mobile",priority:4)
        ]
        state.items[0].updatedAt = Date().addingTimeInterval(-9 * 86400)
        state.items[1].updatedAt = Date().addingTimeInterval(-15 * 86400)
        var meeting = Meeting(title:"Product sync · next little improvements"); meeting.workspace = .linear
        let lines: [(Int,Double,String)] = [(0,4,"We agreed to focus on the editor's first-run experience this week."),(1,9,"Then the empty state should explain what to do next."),
                                            (0,15,"Let's test keyboard navigation before the next release."),(1,21,"I'll review the preview with the team on Friday.")]
        meeting.otherSpeaker = "Casey"
        meeting.segments = lines.enumerated().map { TranscriptSegment(id:$0.offset,start:$0.element.1,text:$0.element.2,end:$0.element.1 + 4,speaker:$0.element.0) }
        meeting.transcript = SpeakerTranscript.text(meeting.segments ?? [],me:SpeakerTranscript.defaultMe,others:"Casey")
        meeting.notes = "Decision: make the first-run flow the priority.\n\nKeep the empty states specific and useful."
        meeting.actions = "Review the preview on Friday. Owner not specified.\nTest keyboard navigation. Owner not specified."
        state.meetings = [meeting]
        state.preferences.streakDates = [Dates.dayString(),Dates.dayString(Date().addingTimeInterval(-86400))]
        for index in state.items.indices { state.items[index].assignedToMe = true; state.items[index].createdByMe = index % 3 == 0 }
        state.pullRequests = [PullRequest(id:"demo:pr1",title:"Improve the media picker empty state",repository:"example/creative-tools",number:128,url:"https://github.com",reviewRequested:true),PullRequest(id:"demo:pr2",title:"Refine the client overview",repository:"example/client-portal",number:42,url:"https://github.com")]
        for key in ["Linear","GitHub"] { state.sync[key] = SyncStamp(label:"Demo data",count:key == "Linear" ? 8:2) }
        return state
    }
    /// A sample "ChatGPT's take" for previews only; real takes come from the agent folder.
    static func take() -> JudgeTake {
        JudgeTake(writtenAt:Date().addingTimeInterval(-25*60),headline:"Finish the editor walkthrough before Friday’s review.",
                  pick:"demo:1",reasons:["Due today and already in progress","The PR review on #128 depends on it","The client handoff has no deadline yet"])
    }
}
