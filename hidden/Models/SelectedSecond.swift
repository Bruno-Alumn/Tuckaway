//
//  SelectedSecond.swift
//  Hidden Bar
//
//  Created by phucld on 12/18/19.
//  Copyright © 2019 Dwarves Foundation. All rights reserved.
//

import Foundation

enum SelectedSecond: Int {
       case fiveSeconds = 0
       case tenSeconds = 1
       case fifteenSeconds = 2
       case thirdtySeconds = 3
       case oneMinus = 4
       
       func toSeconds() -> Double {
           switch self {
           case .fiveSeconds:
               return 5.0
           case .tenSeconds:
               return 10.0
           case .fifteenSeconds:
               return 15.0
           case .thirdtySeconds:
               return 30.0
           case .oneMinus:
               return 60.0
           }
       }
       
       // The nearest choice: a delay set with `defaults write` can be any.
       static func secondToPossition(seconds: Double) -> Int {
           let choices = [fiveSeconds, tenSeconds, fifteenSeconds, thirdtySeconds, oneMinus]
           return choices.min { abs($0.toSeconds() - seconds) < abs($1.toSeconds() - seconds) }?.rawValue ?? 0
       }
   }
