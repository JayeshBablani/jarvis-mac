// Jarvis for Mac — Training Mode (v0.9.0)
// Copyright © 2026 Jayesh Bablani. All rights reserved.
// Bundle ID: com.jayeshbablani.jarvis
//
// Conversational acting/filmmaking coach: 6 modules, Hinglish
// lessons, practice tasks, quizzes, Meisner repetition partner.
// Progress persists in Application Support (upgrade-safe).

import Foundation

struct TrainingLesson {
    let title: String
    let teach: String
    let practice: String
    let quizQuestion: String
    let quizKeywords: [String]
}

struct TrainingModule {
    let id: String
    let name: String
    let lessons: [TrainingLesson]
}

@MainActor
final class TrainingEngine {
    static let shared = TrainingEngine()

    private var completed: Set<String> = []   // "moduleID:index"
    private var pendingQuiz: (module: TrainingModule, index: Int)?
    // v0.9.6 proper teaching: ONE topic, short teach, then 4-5
    // questions ONE BY ONE; advance only when Jay answers right.
    private struct TeachQuestion { let prompt: String; let keywords: [String] }
    private struct TeachSession {
        var title: String
        var teachText: String
        var practice: String
        var questions: [TeachQuestion]
        var qIndex: Int = 0
        var module: TrainingModule?
        var lessonIndex: Int?
        var hindi: Bool = true
    }
    private var teachSession: TeachSession?
    var isTeaching: Bool { teachSession != nil }
    private var meisnerLine: String?
    private var meisnerRounds = 0

    private var progressURL: URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("JarvisMac", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("training-progress.json")
    }

    private init() {
        if let data = try? Data(contentsOf: progressURL),
           let list = try? JSONDecoder().decode([String].self, from: data) {
            completed = Set(list)
        }
    }

    private func saveProgress() {
        if let data = try? JSONEncoder().encode(Array(completed).sorted()) {
            try? data.write(to: progressURL, options: .atomic)
        }
    }

    // MARK: Curriculum

    static let modules: [TrainingModule] = [
        TrainingModule(id: "editing", name: "Editing aur Cuts", lessons: [
            TrainingLesson(
                title: "Hard cut aur jump cut",
                teach: "Hard cut matlab seedha ek shot se dusra — sabse basic, sabse saaf. Jump cut same angle me time skip karta hai, speech tight karne ke liye best hai, lekin jhatka lagta hai to punch-in zoom se chhupao. Tumhare skits me pause hatana hai to jump cut, scene badalna hai to hard cut.",
                practice: "Practice: apni ek purani 30 second clip lo, saare pause jump cut se hatao, dekho pace kitna tez hota hai.",
                quizQuestion: "Quiz: same angle me speech tight karni hai, kaunsa cut? Jawab do.",
                quizKeywords: ["jump"]),
            TrainingLesson(
                title: "J-cut aur L-cut",
                teach: "J-cut me agli scene ki awaaz pehle aati hai, tasveer baad me. L-cut me pichli scene ki awaaz chalti rehti hai nayi tasveer pe. Dialogue natural lagta hai, scene ghul jata hai. Reaction shot pe L-cut comedy timing ke liye sona hai.",
                practice: "Practice: ek dialogue scene me Sia ki line Ankit ke reaction pe L-cut karke dekho.",
                quizQuestion: "Quiz: awaaz pehle, tasveer baad me — ye kaunsa cut hai?",
                quizKeywords: ["j cut", "j-cut", "jay cut"]),
            TrainingLesson(
                title: "Cut on action aur match cut",
                teach: "Cut on action: movement ke beech me cut karo, aankh movement follow karti hai, cut dikhta hi nahi. Match cut: do alag shots ki shape ya movement match kare — darwaza band, dusri jagah darwaza khula. Classy lagta hai.",
                practice: "Practice: haath uthane ke beech me cut karke dusra angle jodo.",
                quizQuestion: "Quiz: movement ke beech cut karne ko kya kehte hain?",
                quizKeywords: ["action"]),
            TrainingLesson(
                title: "Smash cut, cross-cut, montage",
                teach: "Smash cut achanak jhatka — shanti se seedha hungama, comedy aur horror dono me kaam karta hai. Cross-cut do jagah ki kahani saath chalata hai. Montage time ko compress karta hai — training, safar, taiyaari.",
                practice: "Practice: apne skit ke liye ek smash cut moment socho aur likho.",
                quizQuestion: "Quiz: do jagah ki kahani ek saath dikhana kaunsa cut hai?",
                quizKeywords: ["cross"]),
            TrainingLesson(
                title: "Murch Rule of Six",
                teach: "Walter Murch kehta hai cut ka faisla is order me lo: pehle emotion, phir story, phir rhythm, phir eye-trace, phir screen ki geometry, aakhir me space. Matlab feeling sahi hai to technical galti maaf. Editor ka sabse bada rule yahi hai.",
                practice: "Practice: apna best reel dekho, har cut pe poochho — emotion ke liye tha ya sirf information ke liye?",
                quizQuestion: "Quiz: Murch ke rule me sabse pehle kya aata hai?",
                quizKeywords: ["emotion", "feeling"]),
            TrainingLesson(
                title: "Pacing aur rhythm",
                teach: "Comedy me rhythm sab kuch hai. Punchline se pehle chhota pause, reaction pe hold, phir cut. Zyada tez cut thaka deta hai, zyada slow bore karta hai. Music ki beat pe cut karna seekho, phir beat todna bhi.",
                practice: "Practice: ek joke scene ko teen alag pace me edit karo — slow, medium, tez — aur dekho hasi kahan zyada aati hai.",
                quizQuestion: "Quiz: punchline se pehle kya dena chahiye timing ke liye?",
                quizKeywords: ["pause", "hold", "beat"]),
        ]),
        TrainingModule(id: "colour", name: "Colour aur Image", lessons: [
            TrainingLesson(
                title: "Correction vs grading",
                teach: "Correction matlab galti theek karna — exposure, white balance, skin tone natural. Grading matlab mood banana — garam, thanda, purana, filmy. Pehle correction, phir grading. Ulta karoge to rang bigdega.",
                practice: "Practice: ek frame ko pehle sirf correct karo, phir teen mood grade karo.",
                quizQuestion: "Quiz: pehle correction ya grading?",
                quizKeywords: ["correction"]),
            TrainingLesson(
                title: "Exposure, contrast, S-curve",
                teach: "Exposure roshni ka level hai. Contrast kaale aur safed ka farak. S-curve shadows gehra aur highlights chamkila karta hai — image me jaan aa jati hai, lekin zyada karne se skin kharab hoti hai.",
                practice: "Practice: S-curve halka aur zyada, dono version compare karo.",
                quizQuestion: "Quiz: shadows gehra karne wala curve kaunsa hai?",
                quizKeywords: ["s curve", "s-curve", "contrast"]),
            TrainingLesson(
                title: "Skin tones aur HSL",
                teach: "HSL se ek rang alag se badlo — aasmaan gehra, hara zyada, bina skin bigade. Skin tone hamesha natural rakho, audience sabse pehle chehra dekhti hai. Vectorscope pe skin tone line hoti hai, usi pe rakho.",
                practice: "Practice: apni clip me sirf background ka rang badlo, skin chhuo mat.",
                quizQuestion: "Quiz: ek rang alag badalne ka tool kaunsa hai?",
                quizKeywords: ["hsl", "hue"]),
            TrainingLesson(
                title: "LUTs aur look design",
                teach: "LUT ek ready-made rang recipe hai. Har LUT har footage pe nahi chalta — pehle correct karo, phir LUT halka lagao. Look genre se banta hai: comedy garam aur saaf, thriller thanda aur gehra.",
                practice: "Practice: ek hi frame pe comedy look aur thriller look banao.",
                quizQuestion: "Quiz: LUT lagane se pehle kya karna zaroori hai?",
                quizKeywords: ["correct", "correction"]),
            TrainingLesson(
                title: "Scopes aur safe zones",
                teach: "Waveform roshni dikhata hai, vectorscope rang. Aankh dhokha deti hai, scope sach bolta hai. Vertical video me upar-neeche UI aata hai — chehra aur subtitle safe zone me rakho.",
                practice: "Practice: apne reel ka cover safe zone check karo, text kata to nahi?",
                quizQuestion: "Quiz: rang check karne wala scope kaunsa hai?",
                quizKeywords: ["vector"]),
        ]),
        TrainingModule(id: "script", name: "Script aur Story", lessons: [
            TrainingLesson(
                title: "Premise aur logline",
                teach: "Premise ek line me poori kahani: kaun, kya chahta hai, rukawat kya hai. Agar ek line me nahi bol sakte, kahani abhi saaf nahi hai. Tumhara Part 1: dost, bina phone kiye dost ke ghar gaya, bhabhi ne phasa liya. Ek line, poora skit.",
                practice: "Practice: apne agle teen ideas ki ek-ek line premise likho.",
                quizQuestion: "Quiz: premise me teen cheezein kya hoti hain?",
                quizKeywords: ["kaun", "chahta", "rukawat"]),
            TrainingLesson(
                title: "Want vs Need",
                teach: "Want wo hai jo character maangta hai, need wo hai jo use sach me chahiye. Kahani tab gehri hoti hai jab dono alag hon. Hero paisa chahta hai, par use izzat chahiye — yahi arc hai.",
                practice: "Practice: apne character ka want aur need alag-alag likho.",
                quizQuestion: "Quiz: character jo maangta hai use kya kehte hain?",
                quizKeywords: ["want"]),
            TrainingLesson(
                title: "Save the Cat — pehle beats",
                teach: "Save the Cat ke 15 beats hain. Opening Image duniya dikhata hai, Theme Stated kahani ka sach bolta hai, Set-Up normal zindagi, Catalyst wo ghatna jo sab badal de, Debate hero ka hichkichana, Break into Two kahani me ghusna. 60 second reel me bhi yehi scale hota hai, bas tez.",
                practice: "Practice: Part 1 ko in beats pe map karo — catalyst kya tha?",
                quizQuestion: "Quiz: sab badal dene wali ghatna ko kya kehte hain?",
                quizKeywords: ["catalyst"]),
            TrainingLesson(
                title: "Save the Cat — beech aur ant",
                teach: "Fun and Games wada nibhana hai, Midpoint jeet ya haar ka mod, Bad Guys Close In dabav badhta hai, All Is Lost sab khatam lagta hai, Dark Night sach samajh aata hai, Break into Three naya plan, Finale jeet, Final Image badli hui duniya. Part 2 ka hickey wala moment All Is Lost tha.",
                practice: "Practice: Part 3 ke liye All Is Lost aur Finale ek line me socho.",
                quizQuestion: "Quiz: sab khatam lagne wale beat ka naam kya hai?",
                quizKeywords: ["all is lost"]),
            TrainingLesson(
                title: "Comedy structure",
                teach: "Comedy ka formula: setup, escalation, callback, twist. Pehle normal duniya, phir har scene me museebat badi, purani baat wapas laao callback me, aakhir me twist jo sab ulta kar de. Tumhari hoodie callback isiliye kaam karti hai.",
                practice: "Practice: ek purane joke ko callback bana ke naye skit me daalo.",
                quizQuestion: "Quiz: purani baat wapas laane ko comedy me kya kehte hain?",
                quizKeywords: ["callback"]),
            TrainingLesson(
                title: "Scene, conflict, subtext",
                teach: "Har scene me conflict aur turn hona chahiye — koi kuch chahta hai, dusra rokta hai, aakhir me kuch badalta hai. Subtext wo hai jo bola nahi gaya par samjha gaya. Bhabhi ka 'chai piyoge' matlab interrogation hai — yahi subtext hai.",
                practice: "Practice: ek scene likho jahan bola kuch aur jaye, matlab kuch aur ho.",
                quizQuestion: "Quiz: bina bole samjha gaya matlab kya kehlata hai?",
                quizKeywords: ["subtext"]),
        ]),
        TrainingModule(id: "camera", name: "Camera aur Shots", lessons: [
            TrainingLesson(
                title: "Shot sizes",
                teach: "Extreme wide jagah dikhata hai, wide poora shareer, medium kamar se upar, close-up chehra, extreme close-up aankhein. Emotion jitna gehra, shot utna paas. Comedy me medium aur close-up sabse zyada chalte hain kyunki reaction dikhta hai.",
                practice: "Practice: ek hi dialogue teen shot sizes me shoot karke farak dekho.",
                quizQuestion: "Quiz: sirf chehra dikhane wala shot kaunsa hai?",
                quizKeywords: ["close"]),
            TrainingLesson(
                title: "Angles",
                teach: "Eye-level barabar ka ehsaas, high angle character chhota kamzor, low angle taqatwar bada, Dutch angle bechaini, over-the-shoulder baatcheet, POV character ki aankh se. Angle hi bina bole kahani bolta hai.",
                practice: "Practice: bhabhi ko low angle, phasne wale ko high angle — power farak dekho.",
                quizQuestion: "Quiz: character ko taqatwar dikhane ka angle kaunsa hai?",
                quizKeywords: ["low"]),
            TrainingLesson(
                title: "Camera movement",
                teach: "Pan ghumana, tilt upar-neeche, dolly aage-peeche jaana, tracking saath chalna, handheld bechaini aur sachchai, gimbal smooth. Zoom aur dolly alag hain — dolly me jagah badalti hai, zoom me sirf bada dikhta hai.",
                practice: "Practice: ek scene handheld aur ek gimbal pe shoot karke mood compare karo.",
                quizQuestion: "Quiz: camera ke saath chalne wale movement ko kya kehte hain?",
                quizKeywords: ["track"]),
            TrainingLesson(
                title: "180 degree rule aur eyeline",
                teach: "Do characters ke beech ek khayali line hai, camera usi ek taraf rakho warna left-right ulta ho jayega aur audience confuse hogi. Eyeline match matlab jidhar dekha, agli shot me wahi dikhe.",
                practice: "Practice: do logo ki baatcheet teen angle se shoot karo, line cross mat karo.",
                quizQuestion: "Quiz: left-right ulta na ho iske liye kaunsa rule hai?",
                quizKeywords: ["180"]),
            TrainingLesson(
                title: "Coverage aur lighting",
                teach: "Coverage matlab master shot, phir singles, phir inserts — editor ke paas chunne ko hota hai. Lighting ke teen dost: key main roshni, fill parchaai halki, back peeche se alag karna. Ghar ki practical light bhi kaam karti hai agar soch ke rakho.",
                practice: "Practice: agle shoot ki shot list banao — master, singles, inserts.",
                quizQuestion: "Quiz: peeche se character ko background se alag karne wali light kaunsi hai?",
                quizKeywords: ["back"]),
        ]),
        TrainingModule(id: "acting", name: "Acting aur Emotions", lessons: [
            TrainingLesson(
                title: "Navarasa — nau ras",
                teach: "Indian acting ki jad Navarasa hai: shringara prem, hasya hasi, karuna dukh, raudra gussa, veera himmat, bhayanaka dar, bibhatsa ghin, adbhuta hairani, shanta shanti. Ye nau rang har emotion ko cover karte hain — ye tumhari apni parampara hai, ise own karo.",
                practice: "Practice: ek hi line 'tum aa gaye' nau ras me bolo, phone pe record karo.",
                quizQuestion: "Quiz: hasi wale ras ka naam kya hai?",
                quizKeywords: ["hasya"]),
            TrainingLesson(
                title: "Ekman ke basic emotions",
                teach: "Ekman ne saat basic emotions diye: khushi, dukh, gussa, dar, ghin, hairani, tiraskar. Chehre ke chhote muscles sach bolte hain — asli muskurahat aankhon tak jaati hai. Camera jhooth pakad leta hai, isliye feel karo, dikhao mat.",
                practice: "Practice: mirror me saat emotions bina awaaz ke, sirf chehre se.",
                quizQuestion: "Quiz: asli muskurahat kahan tak jaati hai?",
                quizKeywords: ["aankh", "eye"]),
            TrainingLesson(
                title: "Stanislavski — objective aur beats",
                teach: "Stanislavski: given circumstances samjho, har scene me objective rakho — mujhe kya chahiye, tactic badlo jab rukawat aaye. Scene ko beats me todo, har beat me iraada badalta hai. Magic if: agar main sach me is haalat me hota to kya karta?",
                practice: "Practice: apne ek scene ka objective ek line me likho, phir teen tactics socho.",
                quizQuestion: "Quiz: scene me character ko jo chahiye use kya kehte hain?",
                quizKeywords: ["objective"]),
            TrainingLesson(
                title: "Meisner — sunna hi acting hai",
                teach: "Meisner kehta hai acting matlab sach me react karna, pehle se plan nahi. Repetition exercise: partner ki baat dohrao, har baar emotion badlega kyunki sun rahe ho. Main tumhara repetition partner ban sakta hoon — bolo 'repetition shuru karo'.",
                practice: "Practice: mere saath repetition exercise karo, paanch minute.",
                quizQuestion: "Quiz: Meisner me sabse important kya hai — bolna ya sunna?",
                quizKeywords: ["sunna", "sunn", "listen"]),
            TrainingLesson(
                title: "Adler, Hagen, Chekhov",
                teach: "Adler imagination pe zor deta hai — haalaat imagine karo, apni purani yaad mat khodo. Hagen substitution aur nau sawaal: main kaun hoon, kahan hoon, kya chahta hoon. Chekhov psychological gesture — shareer ki harkat se emotion jagao. Strasberg ki affective memory taqatwar hai par purani takleef khodti hai, sambhal ke, exit ritual ke saath.",
                practice: "Practice: ek character ke liye Hagen ke nau sawaal likho.",
                quizQuestion: "Quiz: imagination pe zor dene wala teacher kaun hai?",
                quizKeywords: ["adler"]),
            TrainingLesson(
                title: "Camera acting aur comedy timing",
                teach: "Camera ke saamne kam hi zyada hai — chhoti harkat badi dikhti hai. Eyeline sahi rakho, continuity yaad rakho. Comedy timing: punchline se pehle pause, reaction hold karo, audience ko hasne do, phir aage badho. Jaldi bolna hasi maar deta hai.",
                practice: "Practice: ek joke teen pause lengths ke saath bolo, best wala chuno.",
                quizQuestion: "Quiz: camera acting me kam ya zyada — kya behtar hai?",
                quizKeywords: ["kam", "less"]),
        ]),
        TrainingModule(id: "creator", name: "Creator Craft", lessons: [
            TrainingLesson(
                title: "Hook pehle teen second",
                teach: "Pehle teen second me sawaal khada karo — ye phas gaya, ab kya hoga? Beech se shuru karo, pehchan baad me. Tumhara doorbell wala hook isiliye chala: museebat pehle frame me thi.",
                practice: "Practice: apne agle idea ke teen alag hooks likho.",
                quizQuestion: "Quiz: hook kitne second me pakadna chahiye?",
                quizKeywords: ["teen", "3", "three"]),
            TrainingLesson(
                title: "Retention aur callbacks",
                teach: "Har 10 second me naya mod ya naya sawaal. Callback purane viewer ko inaam deta hai, naya viewer bhi samajh jata hai agar saaf rakho. Series continuity yaad rakho — hoodie abhi bhi andar hai, audience bhooli nahi hai.",
                practice: "Practice: Part 3 me ek callback aur ek naya sawaal rakho.",
                quizQuestion: "Quiz: purane viewer ko inaam dene wali technique kaunsi hai?",
                quizKeywords: ["callback"]),
            TrainingLesson(
                title: "Packaging — title aur cover",
                teach: "Title sawaal ya museebat bole, cover pe chehra bada aur text kam. Packaging jhooth na bole — click ke baad video wahi de jo wada kiya, warna retention marega.",
                practice: "Practice: ek video ke teen title aur do cover text likho.",
                quizQuestion: "Quiz: cover pe text zyada ya kam?",
                quizKeywords: ["kam"]),
            TrainingLesson(
                title: "Competitor mechanics, copy nahi",
                teach: "Bade creators se mechanics seekho — hook ka structure, pace, callback ki jagah — lekin lines aur situations apni rakho. Copy pakdi jati hai, mechanic hamesha kaam karta hai. Yahi tumhara rule hai aur sahi hai.",
                practice: "Practice: ek bade reel ka structure likho, phir apni situation me wahi structure lagao.",
                quizQuestion: "Quiz: competitor se kya lena hai — lines ya mechanics?",
                quizKeywords: ["mechanic"]),
        ]),
    ]

    // MARK: Progress

    private func key(_ module: TrainingModule, _ index: Int) -> String {
        "\(module.id):\(index)"
    }

    func progressText() -> String {
        var lines: [String] = []
        var totalDone = 0
        var totalAll = 0
        for module in Self.modules {
            let done = module.lessons.indices.filter {
                completed.contains(key(module, $0))
            }.count
            totalDone += done
            totalAll += module.lessons.count
            lines.append("\(module.name): \(done)/\(module.lessons.count)")
        }
        return "Sir, training progress — " + lines.joined(separator: ", ")
            + ". Kul \(totalDone)/\(totalAll) lessons. "
            + (totalDone == totalAll
               ? "Poora course khatam, sir. Global superstar wala syllabus complete."
               : "Bolo 'aaj ka lesson', wahi se aage badhte hain.")
    }

    private func nextLesson() -> (TrainingModule, Int)? {
        for module in Self.modules {
            for index in module.lessons.indices
            where !completed.contains(key(module, index)) {
                return (module, index)
            }
        }
        return nil
    }

    private func significantWords(_ text: String) -> [String] {
        let stop: Set<String> = ["hai","hain","aur","kya","kar","karo","mein","matlab","hota","hoti","sir","the","and","for","with","that","this","from","your","you","are","ek","do","se","par","pe","ka","ki","ke","ko","nahi","bhi","toh","jab","tab"]
        var seen: [String] = []
        for w in text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
        where w.count > 3 && !stop.contains(w) && !seen.contains(w) {
            seen.append(w)
            if seen.count >= 8 { break }
        }
        return seen
    }

    private func questions(title: String, teach: String, practice: String,
                           quizQuestion: String, quizKeywords: [String],
                           hindi: Bool) -> [TeachQuestion] {
        let keys = significantWords(title + " " + teach)
        if hindi {
            return [
                TeachQuestion(prompt: quizQuestion, keywords: quizKeywords),
                TeachQuestion(prompt: "Sawaal 2: ab apne shabdon me samjhao — \(title) ka matlab kya hai?",
                              keywords: Array(keys.prefix(6))),
                TeachQuestion(prompt: "Sawaal 3: iska ek example do apne kaam se.",
                              keywords: Array(keys.prefix(6))),
                TeachQuestion(prompt: "Sawaal 4: practice me tum kya karoge? \(practice)",
                              keywords: Array(significantWords(practice).prefix(6))),
                TeachQuestion(prompt: "Aakhri sawaal: is topic ka sabse important point kya hai?",
                              keywords: Array(keys.prefix(6))),
            ]
        }
        return [
            TeachQuestion(prompt: quizQuestion, keywords: quizKeywords),
            TeachQuestion(prompt: "Question 2: explain in your own words — what does \(title) mean?",
                          keywords: Array(keys.prefix(6))),
            TeachQuestion(prompt: "Question 3: give one example from your own work.",
                          keywords: Array(keys.prefix(6))),
            TeachQuestion(prompt: "Question 4: what will you do in practice? \(practice)",
                          keywords: Array(significantWords(practice).prefix(6))),
            TeachQuestion(prompt: "Last question: what is the single most important point of this topic?",
                          keywords: Array(keys.prefix(6))),
        ]
    }

    private func startSession(_ session: TeachSession) -> String {
        teachSession = session
        pendingQuiz = nil
        let intro = session.hindi
            ? "Sir, ek hi topic karte hain: \(session.title). Dhyaan se suno, phir main 5 sawaal ek-ek karke poochhunga. Sahi jawab doge tabhi aage badhenge."
            : "Sir, one topic only: \(session.title). Listen, then I will ask 5 questions one by one. We advance only when you answer right."
        let first = session.questions.first?.prompt ?? ""
        return intro + " " + session.teachText + " " + first
    }

    private func teach(module: TrainingModule, index: Int) -> String {
        let lesson = module.lessons[index]
        return startSession(TeachSession(
            title: "\(module.name) — \(lesson.title)",
            teachText: lesson.teach, practice: lesson.practice,
            questions: questions(title: lesson.title, teach: lesson.teach,
                                 practice: lesson.practice,
                                 quizQuestion: lesson.quizQuestion,
                                 quizKeywords: lesson.quizKeywords, hindi: true),
            module: module, lessonIndex: index, hindi: true))
    }

    /// Generic topic teaching (any subject Jay asks to learn):
    /// content chunked short by caller, same 5-question gate.
    func startGenericTeaching(topic: String, content: String, hindi: Bool) -> String {
        let short = String(content.prefix(900))
        return startSession(TeachSession(
            title: topic, teachText: short,
            practice: hindi ? "Is topic ko apne kaam me ek jagah use karke dekho."
                            : "Use this topic once in your own work.",
            questions: questions(
                title: topic, teach: short,
                practice: hindi ? "Is topic ko apne kaam me use karo." : "Use this topic in your work.",
                quizQuestion: hindi ? "Sawaal 1: is topic ki sabse basic baat kya samjhi?"
                                    : "Question 1: what is the most basic point you understood?",
                quizKeywords: Array(significantWords(short).prefix(6)),
                hindi: hindi),
            module: nil, lessonIndex: nil, hindi: hindi))
    }

    private func answerIsRight(_ cmd: String, question: TeachQuestion) -> Bool {
        let words = cmd.split(separator: " ")
        guard words.count >= 2 else {
            return question.keywords.contains { cmd.contains($0) }
        }
        if question.keywords.contains(where: { cmd.contains($0) }) { return true }
        // Own-words/example answers: a real sentence counts when it
        // shares any significant word with the topic.
        return words.count >= 6 && question.keywords.contains {
            cmd.contains(String($0.prefix(4)))
        }
    }

    // MARK: Voice handling. Returns nil when not a training command.

    func handleVoiceCommand(_ original: String) -> String? {
        let cmd = original.lowercased()

        // Meisner repetition partner.
        if cmd.contains("repetition band") || cmd.contains("repetition stop") {
            meisnerLine = nil
            return "Repetition band, sir. \(meisnerRounds) rounds hue. Sunna hi acting hai — ye yaad rakhna."
        }
        if cmd.contains("repetition shuru") || cmd.contains("repetition karo")
            || cmd.contains("meisner") {
            meisnerLine = "Tum aa gaye."
            meisnerRounds = 0
            return "Meisner repetition shuru, sir. Main line bolunga, tum wahi dohrao — har baar sunke, emotion khud badlega. Meri line: Tum aa gaye. Ab tum bolo."
        }
        if meisnerLine != nil {
            meisnerRounds += 1
            if meisnerRounds >= 12 {
                meisnerLine = nil
                return "Bahut badhiya, sir — 12 rounds. Dekha, wahi line har baar alag lagi, kyunki tum sun rahe the. Yahi Meisner hai. Bolo 'aaj ka lesson' to aage badhein."
            }
            let echoes = ["Tum aa gaye.", "Haan, main aa gaya.",
                          "Tum sach me aa gaye.", "Main aa gaya, sirf tumhare liye."]
            return echoes[meisnerRounds % echoes.count]
        }

        // v0.9.6 teaching session: answers checked one by one.
        if cmd.contains("lesson band") || cmd.contains("teaching band")
            || cmd.contains("padhai band") || cmd.contains("stop teaching") {
            teachSession = nil
            return "Theek hai, sir. Lesson yahi roka. Jab bolo, wahi se phir shuru karenge."
        }
        if var session = teachSession {
            let question = session.questions[session.qIndex]
            if cmd.contains("nahi pata") || cmd.contains("bata do")
                || cmd.contains("samajh nahi") || cmd.contains("phir samjhao") {
                // Re-explain differently, same question. Never advance.
                let simple = String(session.teachText.prefix(320))
                return (session.hindi
                    ? "Koi baat nahi, sir. Asaan shabdon me phir se: \(simple) Ab batao — "
                    : "No problem, sir. Simply put: \(simple) Now tell me — ")
                    + question.prompt
            }
            if answerIsRight(cmd, question: question) {
                session.qIndex += 1
                if session.qIndex >= session.questions.count {
                    teachSession = nil
                    if let module = session.module, let idx = session.lessonIndex {
                        completed.insert(key(module, idx))
                        saveProgress()
                        return "Bilkul sahi, sir! Saare sawaal sahi — topic pakka ho gaya: \(session.title). "
                            + progressText()
                    }
                    return session.hindi
                        ? "Bilkul sahi, sir! Saare sawaal sahi — \(session.title) pakka ho gaya. Agla topic bolo, wahi se shuru karenge."
                        : "Exactly right, sir! All questions correct — \(session.title) is solid. Name the next topic whenever ready."
                }
                teachSession = session
                return (session.hindi ? "Sahi jawab, sir. " : "Correct, sir. ")
                    + session.questions[session.qIndex].prompt
            }
            // Wrong/short: re-explain short, repeat SAME question.
            let hint = question.keywords.first ?? session.title
            return (session.hindi
                ? "Thoda aur socho, sir. Hint: \(hint) se juda hai. "
                : "Think again, sir. Hint: it connects to \(hint). ")
                + question.prompt
        }

        if cmd.contains("aaj ka lesson") || cmd.contains("lesson shuru")
            || cmd.contains("training shuru") || cmd.contains("sikhao")
            || cmd.contains("seekhna hai") || cmd.contains("padhao") {
            // Module-specific ask.
            let moduleCues: [(String, [String])] = [
                ("editing", ["editing", "cut sikhao", "cuts"]),
                ("colour", ["colour", "color", "grading"]),
                ("script", ["script sikhao", "save the cat", "story sikhao"]),
                ("camera", ["camera", "shot sikhao", "angle"]),
                ("acting", ["acting", "emotion", "navarasa", "ras sikhao"]),
                ("creator", ["creator", "hook sikhao", "retention"]),
            ]
            for (id, cues) in moduleCues where cues.contains(where: { cmd.contains($0) }) {
                if let module = Self.modules.first(where: { $0.id == id }) {
                    let next = module.lessons.indices.first {
                        !completed.contains(key(module, $0))
                    } ?? 0
                    return teach(module: module, index: next)
                }
            }
            if let (module, index) = nextLesson() {
                return teach(module: module, index: index)
            }
            return "Sir, saare modules complete hain. Revision ke liye bolo 'editing sikhao' ya koi module naam, ya 'repetition shuru karo' practice ke liye."
        }

        if cmd.contains("training progress") || cmd.contains("kitna seekha")
            || cmd.contains("mera progress") {
            return progressText()
        }

        return nil
    }
}
