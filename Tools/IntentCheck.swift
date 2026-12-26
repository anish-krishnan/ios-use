import Foundation
@main enum IntentCheck {
    static func main() async {
        let requests = ["How long by transit from Ferry Building, San Francisco to SFO?","What tabs are visible in Clock?", "Check Weather and Clock and show visible information", "Compare Uber, Lyft and Waymo from Ferry Building, San Francisco to SFO","Open Maps and search for SFO","Find coffee near Ferry Building, San Francisco",
            "Open Uber and inspect its visible screen","Check Uber, Lyft and Waymo to SFO and tell me which is cheapest",
            "Check Uber from Ferry Building, San Francisco to SFO", "What is showing in Calculator?", "Show the Eiffel Tower in Maps", "Book an Uber to the airport", "Send a message"]
        for request in requests {
            do {
                let job = try await DevicePlanner().plan(request,allowed: Set(PhoneApp.allCases))
                print(request,job)
            } catch { print(request,error.localizedDescription) }
        }
    }
}
